#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""V-7 · ADR-0014「不新增门禁道次」—— 可执行判据（T-20261107-01 甲类第 5 处）。

★ 2026-11-09 舰长裁定（「都做，按最优方案走」）：V-7 定值 **19 → 20 道**；
★ 2026-12-18 舰长裁定例外：V-7 定值 **20 → 22 道**（结构声明闸两守卫升阻断为门禁 20/22、21/22；21/23 道仍必红）。
   唯一新增 = B0c 前半件 L0-b 分片外依赖静态审计（门禁 19/20）。
   ADR-0014 §2.3 已同批登记该例外；本判据语义不变 —— 仍守「不新增道次」，
   期望值仍硬编码取自 ADR 定值（异源，不取现场实测），21 道仍必红。

判据来源（ADR-0014 §2.3 V-7 原文，逐字对齐；下引为 19 道时期原文）
------------------------------------------------
「`grep -c 'echo "--> 门禁 .*/19' gate.sh` = 19，且
 `grep -n '门禁 19/19\\|门禁 .*/20' gate.sh` 命中数 = 0
（**分母非空**：打印全部匹配行清单 + 计数）；`gate.sh` 本批 `git status` 无改动。」

★ 两处口径必须分清（写错任一处，判据就失去意义）
------------------------------------------------
1. **精确锚 = `echo "--> 门禁`**，不是宽松的 `门禁 .*/19`。
   2026-11-07 现场实测：宽松口径返回 **20**，多出的那一处是**注释行**
   `#  本表现行总道数 = **19 道（0–18）**`（`gate.sh:24`）。
   ⇒ 用宽松口径，判据会「自己把自己判红」——数道数的判据必须锚 echo。
   本脚本对两种口径**都打印**，让差异持续可见（selftest 第 3 例专测这一点）。

2. **期望道数必须硬编码 20**（与 V-6 相反；19 道时期硬编码 19）。
   V-7 的判据本体是「道数**不变**」⇒ 期望值必须来自异源（ADR 定值），
   取现场实测值当期望就是「期望=实际」同源 ⇒ 恒真（`PRACTICES A3c` 第 1 条）。
   V-6 的分母反而**必须现场实测**（那里问的是「每道取数来源里有没有 E2」，
   分母是「现有几道」这个事实，不是「应该是几道」这个规格）。

范围边界（本卡守住，勿扩）
--------------------------
本判据**只守「不新增道次」**，不证明「E2 未进必过门」——
把 E2 判定塞进现有第 5 道、不新增 echo 行时道数仍 19、本脚本仍全绿，
此时由 **V-6 主锚**（`check_v6_e2_not_gate.py`，扫描每道取数来源）变红。
道数不变是必要条件、非充分条件（ADR §2.3 §4.2 F-14-2 两条违规形态）。

退出码：0 = 通过；1 = 判据红；2 = 环境不可判定（gate.sh 不存在 / 空扫）。
"""
from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPO_ROOT = ROOT.parent
GATE_REL = "scripts/gate.sh"

# ★ 2026-12-04 扩射程（T-20261204 批）：道数口径**不只写在 gate.sh 里**。
#   实测四处各有一套手写的「N 道」表述，历次道数变更只改了其中一两处 ⇒
#   「同一事实多处表述」的老毛病（gate.sh 说 20、gate-run.sh 说 19、
#   CI 说十九道 0–18、CHECKS.md 说 12 道）。本判据原先只扫 gate.sh ⇒
#   另外三处**回退到旧数字也不会红**，等于射程外的裸奔。
#   本批先把四处数字统一成期望值（这是顺序依赖：先统一再扩，否则一扩就红一串），
#   再把扫描域扩到下面 5 个文件；扩完 EXPECTED_COUNT 仍是 20。
#   ⚠️ 判据只认「**声明总道数的主语**」（N 道门禁 / 门禁 N 道 / 总道数 / 本地 N 道 /
#   gate.sh N 道 / 收尾道（N 道 / N 道全绿 / 编号 0–N），**不认否定词**、
#   也不把「CI 覆盖（6 道）」「CI 未跑（14 道）」这类**子集计数**当总道数。
CROSS_FILES = (
    "scripts/gate.sh",
    "scripts/gate-run.sh",
    "scripts/git-hooks/pre-commit",
    ".github/workflows/flutter_ci.yaml",
    ".ai/CHECKS.md",
)

_CN_NUM = {c: i for i, c in enumerate("零一二三四五六七八九", start=0)}
_CN_NUM.update({"十": 10, "十一": 11, "十二": 12, "十三": 13, "十四": 14,
                "十五": 15, "十六": 16, "十七": 17, "十八": 18, "十九": 19,
                "二十": 20, "二十一": 21, "二十二": 22, "二十三": 23})
_NUM = r"[零一二三四五六七八九十]{1,3}|\d{1,2}"

# 声明「总道数」的主语形态（每条都要求主语在，不是「句子里有数字+道」）
TOTAL_DECLS = (
    (re.compile(rf"({_NUM})\s*道\s*门禁"), "N 道门禁"),
    (re.compile(rf"门禁\s*({_NUM})\s*道(?!数)"), "门禁 N 道"),
    (re.compile(rf"总道数[^\n]{{0,16}}?({_NUM})\s*道"), "总道数 = N 道"),
    (re.compile(rf"本地({_NUM})\s*道"), "本地 N 道"),
    (re.compile(rf"gate\.sh[`\s]*[（(]?\s*({_NUM})\s*道"), "gate.sh N 道"),
    (re.compile(rf"收尾道[（(]\s*({_NUM})\s*道"), "收尾道（N 道"),
    (re.compile(rf"({_NUM})\s*道\s*全绿"), "N 道全绿"),
)
# 「编号 0–N」：末号 N ⇒ 道数 = N+1（CI 头部与 gate.sh 头注都用这个形态）
RANGE_DECL = re.compile(r"编号\s*0\s*[–—\-~]\s*(\d{1,2})")

# ★ 总道数的下界：本仓总道数历来是两位数（12→17→19→20），
#   <10 的「N 道门禁」是子集泛指（「记一道门禁的结果」「四道门禁没有一道检查它」
#   「七道门禁全绿也无法察觉」），不是「一共有几道」。这类行逐行打印为「忽略」。
MIN_TOTAL = 10

# ★ 精确锚（唯一正确的计数口径）
EXACT_ANCHOR = 'echo "--> 门禁'
# ★ 宽松口径（仅用于打印差异，**不用于判定**）。
#   必须与 20 道口径的 `grep -c '门禁 .*/20'` **逐字等价**：`.*` 而非 `\d+`。
#   ★ 2026-11-08 实测教训：初版写 `门禁\s+\d+/19`，漏掉 `gate.sh:24` 的注释行
#   `…与下方 echo「门禁 X/19」一致`（X 非数字）⇒ 宽松口径假报「20 与 19 差 0」
#   （20 道口径下同形：注释写「门禁 X/20」，宽松口径会比精确锚多计 1 行），
#   把「注释会被数成第 20 处」这个关键事实抹掉。判据自己看不全形态 = A3k-4 同款。
LOOSE_RE = re.compile(r"门禁.*/22")
# ★ 期望道数：硬编码，来源 = ADR-0014 §2.3 V-7 定值
#   （2026-11-09 舰长裁定升版：20 道 = 0–19）
EXPECTED_COUNT = 22

# ★ 异常编号形态（ADR 原文两条 + 一条扩展：≥20 的任意道次号）
BAD_PATTERNS = (
    (re.compile(r"门禁\s+22/22"), "末道编号写成 22/22（0–21 语境下应为 21/22）"),
    (re.compile(r"门禁\s+\d+/23"), "出现 /23 编号 ⇒ 道数被扩到 23"),
    (re.compile(r"门禁\s+(?:2[2-9]|[3-9]\d)/"), "出现 ≥22 的道次编号"),
)


def read_text(p: Path) -> str:
    return p.read_text(encoding="utf-8")


def scan(gate_path: Path) -> dict:
    """返回读数字典。空分层（无匹配行）由调用方判 exit 2。"""
    text = read_text(gate_path)
    lines = text.splitlines()
    exact = [(i + 1, ln) for i, ln in enumerate(lines) if EXACT_ANCHOR in ln]
    loose = [(i + 1, ln) for i, ln in enumerate(lines) if LOOSE_RE.search(ln)]
    bad = []
    for i, ln in enumerate(lines):
        for pat, why in BAD_PATTERNS:
            if pat.search(ln):
                bad.append((i + 1, ln.strip(), why))
                break
    return {"lines": len(lines), "exact": exact, "loose": loose, "bad": bad}


def _cn2int(tok: str) -> int | None:
    if tok.isdigit():
        return int(tok)
    return _CN_NUM.get(tok)


def declarations(text: str) -> list[tuple[int, int, str]]:
    """抽「声明总道数」的行：返回 [(行号, 声称的道数, 主语形态)]。

    ★ 判据认**主语**，不认「句子里有没有否定词」——
      同一条「数字+道」在不同主语下语义不同：
        「不新增第 21 道门」= 否认句 ⇒ 无主语 ⇒ 不算声明；
        「CI 覆盖（6 道）」 = 子集    ⇒ 无主语 ⇒ 不算声明；
        「二十道门禁」/「编号 0–19」= 总道数 ⇒ 算声明、必须等于期望值。

    ★ 但主语在也有**泛指**与**总道数**之分，实测踩到（2026-12-04 首跑即红 5 处）：
        「记一道门禁的结果」/「四道门禁没有一道检查它」/「七道门禁全绿也无法察觉」
      —— 这些是**子集小计数**，不是「一共有几道」。故对 <MIN_TOTAL 的「N 道门禁」
      类形态不予采信（仍逐行打印为「忽略」，不静默丢弃）；总道数在本仓历史与现行
      都是两位数（12→17→19→20），所以这条界线不是拍出来的。
    """
    out: list[tuple[int, int, str]] = []
    for ln_no, line in enumerate(text.splitlines(), 1):
        for pat, subject in TOTAL_DECLS:
            for m in pat.finditer(line):
                n = _cn2int(m.group(1))
                if n is not None:
                    out.append((ln_no, n, subject))
        for m in RANGE_DECL.finditer(line):
            out.append((ln_no, int(m.group(1)) + 1, "编号 0–N（末号 N ⇒ 道数 N+1）"))
    return out


def decl_verdict(rel: str, text: str) -> tuple[list[str], list[tuple[int, int, str]],
                                               list[tuple[int, int, str]]]:
    """返回 (失配清单, 采信的声明, 忽略的泛指)。声明数为 0 由调用方判空扫 fail-closed。"""
    all_decls = declarations(text)
    decls = [d for d in all_decls if d[1] >= MIN_TOTAL]
    ignored = [d for d in all_decls if d[1] < MIN_TOTAL]
    fails = [
        f"道数口径 {rel}:{ln} 以「{subject}」声明 = {n} 道，"
        f"与期望 {EXPECTED_COUNT} 不符" for ln, n, subject in decls if n != EXPECTED_COUNT
    ]
    return fails, decls, ignored


def _locate(rel: str) -> Path | None:
    for base in (ROOT, REPO_ROOT):
        p = base / rel
        if p.is_file():
            return p
    return None


def cross_file_report(verbose: bool = True) -> int:
    """扫描 CROSS_FILES 的道数口径，全部必须 = EXPECTED_COUNT。"""
    print(f"\n[扩射程] 跨文件道数口径（{len(CROSS_FILES)} 个文件，期望一律 {EXPECTED_COUNT}）")
    fails: list[str] = []
    empty: list[str] = []
    for rel in CROSS_FILES:
        p = _locate(rel)
        if p is None:
            fails.append(f"找不到 {rel}（fail-closed，不当过）")
            continue
        got, decls, ignored = decl_verdict(rel, read_text(p))
        print(f"  · {rel}: 采信声明 {len(decls)} 处，失配 {len(got)}，"
              f"忽略泛指 {len(ignored)}")
        if verbose:
            for ln, n, subject in ignored:
                print(f"      :{ln} 「{subject}」= {n} 道 ⇒ 忽略（<{MIN_TOTAL} 的泛指，非总道数）")
            for ln, n, subject in decls:
                mark = "OK" if n == EXPECTED_COUNT else "失配"
                print(f"      :{ln} 「{subject}」= {n} 道 ⇒ {mark}")
        if not decls:
            empty.append(rel)
        fails.extend(got)
    for rel in empty:
        fails.append(f"{rel} 内 0 处道数声明 ⇒ 分母为空，不能判绿（fail-closed）")
    if fails:
        for f in fails:
            print(f"[FAIL] {f}")
        return 1
    print(f"[PASS] 跨文件道数口径一致：{len(CROSS_FILES)} 个文件均为 {EXPECTED_COUNT} 道")
    return 0


def report(res: dict, gate_label: str, verbose: bool = True) -> int:
    """verbose=True 时按 ADR 要求打印**全部**匹配行清单（分母非空）；
    selftest 用 verbose=False 只打印摘要，避免合成样本刷屏。"""
    n = len(res["exact"])
    print(f"V-7 道数守卫 · 扫描对象 = {gate_label}（{res['lines']} 行）")
    print(f"精确锚 = {EXACT_ANCHOR!r}（计数口径）")

    print(f"\n[分母非空] 精确锚匹配行清单（{n} 行）：")
    if verbose:
        for ln_no, ln in res["exact"]:
            print(f"  {gate_label}:{ln_no}: {ln.strip()}")
    else:
        print("  （selftest 摘要模式：清单略，真跑打印全部）")

    print(f"\n[口径对照] 宽松口径 门禁 .*/22 命中 {len(res['loose'])} 行"
          f"（差 {len(res['loose']) - n} 行 = 注释/非 echo 行；**不用于判定**）")
    if verbose:
        for ln_no, ln in res["loose"]:
            if EXACT_ANCHOR not in ln:
                print(f"  [非 echo 行，宽松口径误计] {gate_label}:{ln_no}: {ln.strip()}")

    print(f"\n道数 = {n} / 期望 {EXPECTED_COUNT}")
    print(f"[分母非空] 异常编号扫描（{len(res['bad'])} 行命中，期望 0）：")
    if verbose:
        for ln_no, ln, why in res["bad"]:
            print(f"  [命中] {gate_label}:{ln_no}: {ln} —— {why}")
    if not res["bad"]:
        print("  （无命中）")
    elif not verbose:
        print(f"  （selftest 摘要模式：{len(res['bad'])} 行清单略）")

    fails = []
    if n != EXPECTED_COUNT:
        fails.append(f"道数 {n} ≠ 期望 {EXPECTED_COUNT}（V-7：不新增门禁道次）")
    if res["bad"]:
        fails.append(f"异常道次编号 {len(res['bad'])} 处（见上清单）")

    print()
    if fails:
        for f in fails:
            print(f"[FAIL] {f}")
        print("\n处置：本 ADR 的验证层语义判定**不得新增门禁道次**"
              "（22 道为 2026-12-18 舰长裁定例外；20 道为 2026-11-09 例外）。"
              "\n  再增道次须另批报批并同步 ADR 定值。")
        return 1
    print(f"[PASS] V-7：道数 = {n}（期望 {EXPECTED_COUNT}）· 异常编号 0 命中"
          f" · 精确锚与宽松口径差 {len(res['loose']) - n} 行（已逐行打印，非注释误计）。")
    return 0


# ─────────────────────────── selftest ───────────────────────────

def _mk_gate(path: Path, n: int, comment: bool = False, last_bad: str | None = None) -> None:
    """造一份 n 道的 gate.sh 样本；last_bad 替换末道编号（造异常编号而不改道数）。"""
    out = []
    if comment:
        # ★ 逐字照抄真文件 gate.sh:24 的形态（`门禁 X/19`，X 非数字）
        out.append('#      本表现行总道数 = **22 道（0–21）**，与下方 echo「门禁 X/22」一致。')
    for k in range(n):
        seq = f"{k}/{n}"
        if last_bad is not None and k == n - 1:
            seq = last_bad
        out.append(f'echo "--> 门禁 {seq}: 道 {k}"')
    path.write_text("\n".join(out) + "\n", encoding="utf-8")


def selftest() -> int:
    print("=" * 68)
    print("selftest · 用合成样本证明判据有牙（可红可绿）")
    print("=" * 68)
    # ★ 第二列 expect_loose 不是「道数」，而是要证明「宽松口径**不是**道数计数器」：
    #   ② 21 道时它数成 **0**（所有 echo 都写 /21，不匹配 /20）—— 比多计 1 更危险；
    #   ③ 20 道 + 注释时它数成 **21**（注释里的「门禁 X/20」被算一道）。
    #   两个方向都错 ⇒ 精确锚是唯一可用的计数口径。
    cases = [
        ("① 正例：22 道，无注释，无异常编号", dict(n=22), 0, 22),
        ("② 负例：21 道 ⇒ 宽松口径反而数成 0（全部 /21，不匹配 /22）", dict(n=21), 1, 0),
        ("③ 边界：22 道 + 注释行「…echo「门禁 X/22」一致」"
         "（精确锚 22 / 宽松 23，差 1 行 = 注释）", dict(n=22, comment=True), 0, 23),
        ("④ 负例：22 道但末道编号写成 22/22（异常编号，道数不变）",
         dict(n=22, last_bad="22/22"), 1, 22),
        ("⑤ 负例：23 道 + 一道写成 /23（道数已变 23）", dict(n=23, last_bad="21/23"), 1, 0),
    ]
    failed = 0
    with tempfile.TemporaryDirectory() as td:
        for i, (name, kw, expect_rc, expect_loose) in enumerate(cases, 1):
            p = Path(td) / f"gate_case{i}.sh"
            _mk_gate(p, **kw)
            print(f"\n--- 用例 {name}")
            res = scan(p)
            rc = report(res, p.name, verbose=False)
            # ★ 第二条断言：宽松口径必须把注释行也数进去（否则「差 0 行」是假读数）
            loose_ok = len(res["loose"]) == expect_loose
            ok = rc == expect_rc and loose_ok
            print(f"    期望 rc={expect_rc} · 实测 rc={rc} ⇒ {'OK' if rc == expect_rc else '不符'}")
            print(f"    期望宽松口径={expect_loose} · 实测={len(res['loose'])}"
                  f" ⇒ {'OK' if loose_ok else '不符（正则与 bash 不等价）'}")
            failed += 0 if ok else 1
    # ★ 2026-12-04 扩射程后新增一组：跨文件「道数声明」的识别力自测。
    #   目的 = 证明「认主语」不是「认数字」：子集计数（CI 覆盖 6 道）与总道数
    #   声明（二十道门禁 / 编号 0–19）必须被区别对待，且旧数字必须红。
    decl_cases = [
        ("⑥ 正例：收尾道（22 道全量）", "gate-run.sh",
         "#   bash scripts/gate-run.sh   # = 收尾道（22 道全量），默认即此项", 0, 1),
        ("⑦ 负例：收尾道（20 道全量）⇒ 必红", "gate-run.sh",
         "#   bash scripts/gate-run.sh   # = 收尾道（20 道全量），默认即此项", 1, 1),
        ("⑧ 正例：二十二道，编号 0–21", "flutter_ci.yaml",
         "# 本地权威口径 = yuesheng-flutter/scripts/gate.sh（二十二道，编号 0–21）。", 0, 2),
        ("⑨ 负例：二十道 + 编号 0–19 ⇒ 两处都红", "flutter_ci.yaml",
         "# 本地权威口径 = yuesheng-flutter/scripts/gate.sh（二十道，编号 0–19）。", 2, 2),
        ("⑩ 边界：子集计数「CI 覆盖（6 道）」**不算**总道数声明", "flutter_ci.yaml",
         "#   CI 覆盖（6 道）：0 format · 1 analyze · 2 test · 3 circular · 4 secrets", 0, 0),
        ("⑪ 正例：22 道门禁里，没有任何一处…（主语 N 道门禁）", "CHECKS.md",
         "# 系统性检查流程 — 找出 22 道门禁查不出的漏网 bug", 0, 1),
        ("⑫ 负例：12 道门禁 ⇒ 必红", "CHECKS.md",
         "# 系统性检查流程 — 找出 12 道门禁查不出的漏网 bug", 1, 1),
        ("⑬ 边界：否认句「不新增第 23 道门」无主语 ⇒ 不算声明", "gate-run.sh",
         "# 原地扩写不新增第 23 道门（check_v7_gate_count.py 硬编码 22）", 0, 0),
        ("⑭ 边界：泛指「记一道门禁的结果」<10 ⇒ 忽略，不算总道数", "gate.sh",
         "# 记录一道门禁的结果。", 0, 0),
        ("⑮ 边界：泛指「七道门禁全绿」<10 ⇒ 忽略（实测 gate.sh:720 原句）", "gate.sh",
         "# 任何文件行数字段。⇒ 伪拆分是**唯一一种七道门禁全绿也无法察觉**的劣化形态。", 0, 0),
    ]
    for name, rel, text, expect_fails, expect_decls in decl_cases:
        print(f"\n--- 用例 {name}")
        got, decls, ignored = decl_verdict(rel, text)
        print(f"    样本：{text.strip()[:70]}")
        print(f"    采信 {len(decls)} 处 / 失配 {len(got)} 处 / 忽略泛指 {len(ignored)} 处")
        ok = len(got) == expect_fails and len(decls) == expect_decls
        print(f"    期望 失配={expect_fails}·声明={expect_decls} ⇒ "
              f"{'OK' if ok else '不符'}")
        failed += 0 if ok else 1

    print()
    if failed:
        print(f"[SELFTEST FAIL] {failed} 例不符预期 ⇒ 判据自身不可信，不得用于验收。")
        return 1
    print(f"[SELFTEST PASS] {len(cases) + len(decl_cases)} 例全部符合预期"
          f"（红例必红、绿例必绿、注释边界不吃、子集计数不误读）。")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(add_help=True, description="V-7 道数守卫（ADR-0014）")
    ap.add_argument("--selftest", action="store_true", help="跑合成样本自测（不碰真文件）")
    ap.add_argument("--gate", default=str(ROOT / GATE_REL), help="gate.sh 路径（默认仓库内）")
    args = ap.parse_args(argv)

    if args.selftest:
        return selftest()

    gate = Path(args.gate)
    if not gate.is_file():
        print(f"[EXIT 2] 环境不可判定：找不到 {gate}（fail-closed，不当过）")
        return 2
    res = scan(gate)
    if not res["exact"]:
        print(f"[EXIT 2] 空扫：{gate} 内 0 行匹配精确锚 {EXACT_ANCHOR!r}"
              f" ⇒ 判据的分母为空，不能判绿（fail-closed）")
        return 2
    label = GATE_REL if gate == ROOT / GATE_REL else str(gate)
    rc = report(res, label)
    # ★ 扩射程：道数口径的另外四处（gate-run / pre-commit / CI / CHECKS）同批判定。
    #   放在 report 之后 ⇒ 先看到「gate.sh 自己几道」，再看「外面几处写的是几道」。
    cross_rc = cross_file_report()
    if rc == 0 and cross_rc != 0:
        return cross_rc
    return rc


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
