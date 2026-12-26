#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""跨模型稳定性探测装置（回执 §三十）。

为什么要这个装置
----------------
舰长的诉求不是「换一个模型再验一遍判词准不准」，而是「同一份输入打给多个模型，
看诊断结论稳不稳」。判词准不准（体验裁判）是他的事，稳不稳（工程指标）是我的事。

装置怎么保证「同一份输入」
------------------------
system prompt 直接取自产品真机跑的日志（e2e 里 `[PROMPT-DUMP]` 打出来的那条），
不在这里重抄一遍 —— 重抄的 prompt 一改就漂，测的就不是产品了。
user 正文由 `--chapter` 指定，同一个文件喂给所有模型。

用法
----
    python outputs/multimodel_probe.py --log outputs/e2e_dump2.log \
        --chapter outputs/multimodel/ch1.txt --config outputs/multimodel/models.json \
        --rounds 3

    python outputs/multimodel_probe.py --selftest      # 零费用自测装置本身

指标口径
--------
- ok_rate        解析出合法诊断块的比例（失败即产品侧会落失败卡）
- 判项 Jaccard   两个结果「命中了哪些症候」的集合相似度（1=完全一致）
- 档位一致率    两结果同一症候的 severity 是否相同（只在共有症候上算）
- 引文命中率     evidence 每条是否真的出现在章节正文里（长度>=5 才判）

诚实边界
--------
Jaccard 低不等于谁错，只说明「这个输入下模型之间不发散」。要不要据此调判据，
是判词准不准的问题，归舰长。装置只负责把发散摆出来。
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, HTTPServer
from itertools import combinations
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT_ROOT = HERE.parent / "outputs" / "multimodel"
KEY_FILE = Path(os.path.expanduser("~")) / ".yuesheng" / "llm_env.json"

BLOCK_RE = re.compile(r"\[YS_DIAGNOSIS\](.*?)\[/YS_DIAGNOSIS\]", re.S)
DUMP_RE = re.compile(r"\[PROMPT-DUMP\]\s*(.*)")


# ---------------------------------------------------------------- 取 prompt
REQ_RE = re.compile(r"\[REQ-B64 (\w+) (\d+)/(\d+)\] (\S+)")


def load_requests(log_path: Path) -> dict:
    """从 e2e 日志还原产品真实请求体（替身 `_dumpReq` 打的 base64 分段）。

    返回 {'diag': {...}, 'editor': {...}}。产品拼给模型的 system prompt 不进 DB，
    这条通道是唯一「零费用拿到真 prompt」的路子，别改用 Python 重抄 prompt。
    """
    text = log_path.read_text(encoding="utf-8", errors="replace")
    parts: dict[str, dict[int, str]] = {}
    for m in REQ_RE.finditer(text):
        parts.setdefault(m.group(1), {}).setdefault(int(m.group(2)), m.group(4))
    out = {}
    for kind, chunks in parts.items():
        try:
            raw = base64.b64decode("".join(chunks[i] for i in sorted(chunks)))
            out[kind] = json.loads(raw.decode("utf-8"))
        except Exception:  # noqa: BLE001 残缺分段就跳过，不猜
            continue
    if not out:
        sys.exit(f"日志里没有可还原的 [REQ-B64]：{log_path}")
    return out


def input_coherence(messages) -> bool:
    """system 里有没有引用到 user 的正文。

    产品的注入块会把「当前章节主引用」嵌进 system。用 `--chapter` 只替 user、
    不替 system 里的主引用时，输入就自相矛盾（子代理当场报过这个：system 里还是
    「第一章：楼道」的草稿）。这种输入拿来比**稳定性**仍公平（同输入打不同模型），
    但**绝对判词不可信** —— 所以这里显式标出来，别让它悄悄进结论。
    """
    sys_text = norm("".join(m["content"] for m in messages
                            if m.get("role") == "system"))
    users = [m["content"] for m in messages if m.get("role") == "user"]
    if not users:
        return False
    u = norm(users[-1])
    if len(u) < 30:
        return False
    # user 里既有正文也有大段输出要求，头/中/尾取样常落在指令上 ⇒ 按 20 字窗口滑全篇，
    # 统计有多少窗口出现在 system 里（正文窗口会命中，指令窗口不会）。>=2 即同源。
    hits = sum(1 for i in range(0, len(u) - 20, 20) if u[i:i + 20] in sys_text)
    return hits >= 2


# ---------------------------------------------------------------- 解析回包
def extract_block(content: str):
    """返回 (ok, syndromes列表 或 None, 失败原因)。只做装置侧最小解析。"""
    if not content:
        return False, None, "empty"
    m = BLOCK_RE.search(content)
    if not m:
        return False, None, "no_block"
    raw = m.group(1).strip()
    try:
        obj = json.loads(raw)
    except json.JSONDecodeError as exc:
        return False, None, f"bad_json:{exc.msg}"
    if not isinstance(obj, dict):
        return False, None, "root_not_object"
    syns = obj.get("syndromes")
    if not isinstance(syns, list):
        return False, None, "syndromes_not_list"
    out = []
    for s in syns:
        if not isinstance(s, dict):
            continue
        sid = s.get("syndrome_id")
        out.append({
            "id": sid if isinstance(sid, str) else None,
            "name": s.get("name") if isinstance(s.get("name"), str) else "",
            "sev": str(s.get("severity", "")),
            "evidence": [e for e in (s.get("evidence") or []) if isinstance(e, str)],
        })
    return True, out, None


def norm(s: str) -> str:
    """引文比对前归一：去空白与常见标点。"""
    return re.sub(r"[\s，。！？、；：“”‘’（）《》…—\-·,.!?;:\"'()]+", "", s or "")


def quote_hit_rate(syns, chapter_norm: str) -> float:
    evs = [(e, norm(e)) for s in syns for e in s["evidence"]]
    evs = [(e, n) for e, n in evs if len(n) >= 5]
    if not evs:
        return 1.0
    return sum(1 for _, n in evs if n in chapter_norm) / len(evs)


# ---------------------------------------------------------------- 指标
def jaccard(a: set, b: set) -> float:
    if not a and not b:
        return 1.0
    return len(a & b) / len(a | b)


def sev_agree(a, b) -> float | None:
    ma = {s["id"] or s["name"]: s["sev"] for s in a}
    mb = {s["id"] or s["name"]: s["sev"] for s in b}
    shared = set(ma) & set(mb)
    if not shared:
        return None
    return sum(1 for k in shared if ma[k] == mb[k]) / len(shared)


def key_of(s):
    return s["id"] or s["name"] or "?"


# ---------------------------------------------------------------- 调用
def call_model(model: dict, messages: list, timeout: int = 180):
    url = model["base_url"].rstrip("/") + "/chat/completions"
    body = json.dumps({
        "model": model["name"],
        "messages": messages,
        "temperature": model.get("temperature", 0.3),
        "stream": False,
    }).encode("utf-8")
    req = urllib.request.Request(url, data=body, method="POST", headers={
        "Content-Type": "application/json",
        "Authorization": f"Bearer {model['api_key']}",
    })
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            data = json.loads(resp.read().decode("utf-8", "replace"))
    except urllib.error.HTTPError as exc:
        return {"error": f"http_{exc.code}", "cost_s": time.time() - t0}
    except Exception as exc:  # noqa: BLE001 网络层什么都可能抛
        return {"error": f"call_failed:{type(exc).__name__}", "cost_s": time.time() - t0}
    cost_s = time.time() - t0
    try:
        content = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError):
        return {"error": "bad_envelope", "cost_s": cost_s}
    usage = data.get("usage") or {}
    return {"content": content, "cost_s": cost_s, "usage": usage}


# ---------------------------------------------------------------- 汇总
def summarize(runs, models, chapter_norm):
    """runs: [{model, idx, ok, syns, reason, cost_s}]"""
    lines = []
    by_model = {}
    for r in runs:
        by_model.setdefault(r["model"], []).append(r)

    lines.append("| 模型 | 轮次 | 解析成功 | 平均判项数 | 引文命中率 | 平均耗时(s) |")
    lines.append("|---|---|---|---|---|---|")
    for m in models:
        rs = by_model.get(m["name"], [])
        ok = [r for r in rs if r["ok"]]
        q = [quote_hit_rate(r["syns"], chapter_norm) for r in ok] or [0.0]
        n = [len(r["syns"]) for r in ok] or [0]
        c = [r["cost_s"] for r in rs] or [0.0]
        lines.append("| {} | {} | {}/{} | {:.1f} | {:.0%} | {:.1f} |".format(
            m["name"], len(rs), len(ok), len(rs), sum(n) / len(n), sum(q) / len(q),
            sum(c) / len(c)))

    # 判项集合相似度：同模型内（稳定性）+ 跨模型（可移植性）
    def sets_of(name):
        return [{key_of(s) for s in r["syns"]} for r in by_model.get(name, []) if r["ok"]]

    lines.append("")
    lines.append("判项集合 Jaccard（同模型=自稳；跨模型=互通）")
    lines.append("")
    lines.append("| 组合 | 平均 Jaccard | 说明 |")
    lines.append("|---|---|---|")
    for m in models:
        ss = sets_of(m["name"])
        if len(ss) >= 2:
            v = [jaccard(a, b) for a, b in combinations(ss, 2)]
            lines.append(f"| {m['name']} 自身 | {sum(v)/len(v):.2f} | 多轮之间 |")
    for a, b in combinations([m["name"] for m in models], 2):
        sa, sb = sets_of(a), sets_of(b)
        if not sa or not sb:
            lines.append(f"| {a} × {b} | — | 有一侧全失败 |")
            continue
        v = [jaccard(x, y) for x in sa for y in sb]
        lines.append(f"| {a} × {b} | {sum(v)/len(v):.2f} | 全部配对 |")

    # 档位一致率
    lines.append("")
    lines.append("同症候档位一致率")
    lines.append("")
    for a, b in combinations([m["name"] for m in models], 2):
        ok_a = [r["syns"] for r in by_model.get(a, []) if r["ok"]]
        ok_b = [r["syns"] for r in by_model.get(b, []) if r["ok"]]
        vals = [sev_agree(x, y) for x in ok_a for y in ok_b]
        vals = [v for v in vals if v is not None]
        if vals:
            lines.append(f"- {a} × {b}: {sum(vals)/len(vals):.0%}（{len(vals)} 对共有症候）")
    return "\n".join(lines)


# ---------------------------------------------------------------- 自测
SELFTEST_SYSTEM = "你是诊断器，输出 [YS_DIAGNOSIS]{...}[/YS_DIAGNOSIS]。"
SELFTEST_CHAPTER = "他推开门，屋里一片漆黑。赵铁柱笑道：“你来了。”林川没有回答。"


def _fake_reply(kind: int) -> str:
    if kind == 0:
        return ('好。\n[YS_DIAGNOSIS]{"syndromes":[{"syndrome_id":"P001","name":"情绪标签化",'
                '"severity":"L2","evidence":["他推开门，屋里一片漆黑"]}],"confidence":0.8}'
                '[/YS_DIAGNOSIS]')
    if kind == 1:
        return ('嗯。\n[YS_DIAGNOSIS]{"syndromes":[{"syndrome_id":"P001","name":"情绪标签化",'
                '"severity":"L3","evidence":["赵铁柱笑道"]}],"confidence":0.6}'
                '[/YS_DIAGNOSIS]')
    return "这次没有出块。"


def run_selftest() -> int:
    """起两个本地假上游，验证「调用→解析→指标→汇总」全链路，不花钱。"""
    # 注意：call_model 会在 base_url 后面拼 /chat/completions，键必须带全
    replies = {"/a/chat/completions": 0, "/b/chat/completions": 1}

    class H(BaseHTTPRequestHandler):
        def do_POST(self):  # noqa: N802
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            kind = replies.get(self.path, 0)
            payload = json.dumps({
                "choices": [{"message": {"role": "assistant", "content": _fake_reply(kind)}}],
                "usage": {"prompt_tokens": 10, "completion_tokens": 20},
            }).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, *a):  # 静音
            pass

    srv = HTTPServer(("127.0.0.1", 0), H)
    import threading
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    port = srv.server_address[1]
    models = [
        {"name": "fake-a", "base_url": f"http://127.0.0.1:{port}/a", "api_key": "x"},
        {"name": "fake-b", "base_url": f"http://127.0.0.1:{port}/b", "api_key": "x"},
    ]
    chapter_norm = norm(SELFTEST_CHAPTER)
    runs = []
    for m in models:
        for i in range(2):
            res = call_model(m, [{"role": "system", "content": SELFTEST_SYSTEM},
                                 {"role": "user", "content": SELFTEST_CHAPTER}], timeout=10)
            ok, syns, reason = extract_block(res.get("content", ""))
            runs.append({"model": m["name"], "idx": i, "ok": ok, "syns": syns,
                         "reason": reason, "cost_s": res.get("cost_s", 0.0)})
    srv.shutdown()

    ok_n = sum(1 for r in runs if r["ok"])
    vals = [jaccard({key_of(s) for s in a["syns"]}, {key_of(s) for s in b["syns"]})
            for a, b in combinations([r for r in runs if r["ok"]], 2)]
    q = quote_hit_rate(runs[0]["syns"], chapter_norm)
    checks = [
        ("4 次调用全部解析成功", ok_n == 4),
        ("同判项跨模型 Jaccard=1.00", abs(sum(vals) / len(vals) - 1.0) < 1e-9),
        # runs 顺序是 a#0,a#1,b#0,b#1；同模型两轮同档，跨模型才该不一致
        ("档位 L2/L3 不同 ⇒ 一致率 0", sev_agree(runs[0]["syns"], runs[2]["syns"]) == 0.0),
        ("引文命中率 100%", abs(q - 1.0) < 1e-9),
        ("空回包被记为 no_block", extract_block("")[2] == "empty"),
        ("坏 JSON 被记为 bad_json", extract_block("[YS_DIAGNOSIS]{oops}[/YS_DIAGNOSIS]")[2]
         .startswith("bad_json") if extract_block("[YS_DIAGNOSIS]{oops}[/YS_DIAGNOSIS]")[2] else False),
    ]
    for name, passed in checks:
        print(("  OK  " if passed else "  FAIL") + "  " + name)
    bad = [n for n, p in checks if not p]
    print(f"\nSELFTEST: {len(checks) - len(bad)}/{len(checks)} 通过")
    return 0 if not bad else 1


# ---------------------------------------------------------------- main
def resolve_models(path: Path):
    """base_url / api_key 填 "@default" 就复用 ~/.yuesheng/llm_env.json 那一组，
    这样同一家 provider 的不同模型（如 deepseek-chat / deepseek-reasoner）零配置可测；
    要加别家再补自己的 base_url+api_key。"""
    cfg = json.loads(path.read_text(encoding="utf-8"))
    env = {}
    if KEY_FILE.exists():
        try:
            env = json.loads(KEY_FILE.read_text(encoding="utf-8"))
        except Exception:  # noqa: BLE001 配置坏了不该让装置崩
            env = {}
    out = []
    for m in cfg["models"]:
        base = m.get("base_url") or ""
        key = m.get("api_key") or ""
        if base in ("", "@default"):
            base = env.get("base_url", "")
        if key in ("", "@default"):
            key = env.get("api_key", "")
        out.append({
            "name": m["name"],
            "base_url": base,
            "api_key": key,
            "temperature": m.get("temperature", 0.3),
        })
    missing = [m["name"] for m in out if not m["api_key"] or not m["base_url"]]
    if missing:
        sys.exit(f"这些模型缺 base_url 或 api_key：{missing}")
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", help="含 [PROMPT-DUMP] 的 e2e 日志")
    ap.add_argument("--chapter", help="章节正文文件（UTF-8）")
    ap.add_argument("--config", help="模型配置 JSON")
    ap.add_argument("--rounds", type=int, default=2)
    ap.add_argument("--selftest", action="store_true", help="零费用自测装置本身")
    ap.add_argument("--capture-only", action="store_true",
                    help="只还原请求体并存盘（不调模型、不花钱）")
    ap.add_argument("--emit-input", action="store_true",
                    help="导出一份人读/子代理可读的探针输入（不调模型、不花钱）")
    ap.add_argument("--emit-name", default="input.txt", help="导出文件名")
    ap.add_argument("--emit-fixture", metavar="REPLY_FILE",
                    help="把某份异模型回包写成 integration_test/fixtures/alt_reply.dart"
                         "（dart-define 传长串会让 Gradle 报「文件名太长」，改走编译期常量）")
    args = ap.parse_args()

    if args.selftest:
        return run_selftest()

    if args.emit_fixture:
        reply_path = Path(args.emit_fixture)
        if not reply_path.is_absolute():
            reply_path = (Path.cwd() / reply_path).resolve()
        body = reply_path.read_text(encoding="utf-8")
        if "'''" in body:
            sys.exit("回包里出现三引号，raw string 装不下，先处理再注入")
        fixture = (HERE.parent / "integration_test" / "fixtures" / "alt_reply.dart")
        fixture.parent.mkdir(parents=True, exist_ok=True)
        fixture.write_text(
            "// 由 outputs/multimodel_probe.py --emit-fixture 生成，勿手改。\n"
            f"// 来源：{reply_path.name}（{len(body)} 字）\n"
            "// 内容 = 另一个模型对产品真 prompt 的原样回包，用于第三用例「吃得下吗」。\n"
            f"const String kAltModelReply = r'''{body}''';\n"
            f"const String kAltModelSource = r'{reply_path.name}';\n",
            encoding="utf-8")
        print(f"fixture：{fixture}（{len(body)} 字）")
        return 0

    if not args.log:
        ap.error("缺 --log（或 --selftest / --emit-fixture）")

    reqs = load_requests(Path(args.log))
    diag = reqs.get("diag") or next(iter(reqs.values()))
    messages = diag.get("messages") or []
    if not messages:
        sys.exit("请求体里没有 messages")

    chapter = Path(args.chapter).read_text(encoding="utf-8") if args.chapter else ""
    if chapter:
        # 换正文：替掉最后一条 user，其余（system 协议、few-shot、decoding 提示）原样保留
        for m in reversed(messages):
            if m.get("role") == "user":
                m["content"] = chapter
                break
    chapter_norm = norm(" ".join(m["content"] for m in messages if m.get("role") == "user"))

    if args.capture_only:
        cdir = OUT_ROOT / "captured"
        cdir.mkdir(parents=True, exist_ok=True)
        (cdir / "diag_req.json").write_text(
            json.dumps(diag, ensure_ascii=False, indent=1), encoding="utf-8")
        coherent = input_coherence(messages)
        print(f"model={diag.get('model')}  messages={len(messages)}  "
              f"主引用同源={coherent}")
        if not coherent:
            print("  ⚠ system 里的主引用与 user 不同源：稳定性可比，绝对判词不可信")
        for i, m in enumerate(messages):
            print(f"  [{i}] {m.get('role'):9s} {len(m.get('content') or ''):6d} 字")
        print(f"\n存：{cdir / 'diag_req.json'}")
        return 0

    if args.emit_input:
        # 原样导出（只加段落标题与硬换行，不动一个字）：给子代理当「被测模型」用，
        # 它读到什么就等同于模型收到什么，避免我手抄造成输入漂移。
        pdir = OUT_ROOT / "probes"
        pdir.mkdir(parents=True, exist_ok=True)
        coherent = input_coherence(messages)
        out = ["# 探针输入：产品真机诊断请求（原样导出，勿改一字）", ""]
        out.append(f"## ⚠ 主引用与 user 同源 = {coherent}")
        out.append("")
        for i, m in enumerate(messages):
            body = m.get("content") or ""
            out.append(f"## messages[{i}] role={m.get('role')} len={len(body)}")
            out.append("")
            for j in range(0, len(body), 100):
                out.append(body[j:j + 100])
            out.append("")
        (pdir / args.emit_name).write_text("\n".join(out), encoding="utf-8")
        print(f"导出：{pdir / args.emit_name}（{len(out)} 行）")
        return 0

    if not args.config:
        ap.error("缺 --config（或 --selftest / --capture-only）")
    models = resolve_models(Path(args.config))

    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    run_dir = OUT_ROOT / f"run_{stamp}"
    run_dir.mkdir(parents=True, exist_ok=True)
    (run_dir / "request.json").write_text(
        json.dumps(diag, ensure_ascii=False, indent=1), encoding="utf-8")

    runs = []
    with (run_dir / "raw.jsonl").open("w", encoding="utf-8") as fh:
        for m in models:
            for i in range(args.rounds):
                res = call_model(m, messages)
                ok, syns, reason = extract_block(res.get("content", ""))
                rec = {"model": m["name"], "idx": i, "ok": ok, "syns": syns,
                       "reason": reason or res.get("error"), "cost_s": res.get("cost_s", 0.0),
                       "usage": res.get("usage") or {}, "content": res.get("content", "")}
                runs.append(rec)
                fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
                print(f"  {m['name']} #{i}  ok={ok}  {reason or ''}")

    summary = summarize(runs, models, chapter_norm)
    (run_dir / "summary.md").write_text(
        f"# 跨模型稳定性探测 {stamp}\n\n"
        f"请求体取自 e2e 真机日志（model={diag.get('model')}，"
        f"messages {len(messages)} 条）/ {len(models)} 模型 × {args.rounds} 轮\n\n"
        f"{summary}\n", encoding="utf-8")
    print("\n" + summary)
    print(f"\n落盘：{run_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())