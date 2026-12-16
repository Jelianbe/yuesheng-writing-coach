#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_criterion_consumption.py — check A · 判据-消费闸（T-20261215-03 §2.1）。

背景
----
月笙缺陷产线「判据与执行分离」：判据模块（判定引文是否命中、证据是否可定位、
支撑是否成立）写好了，但判据产出只在**读侧**（给模型 / 给卡片看）被消费，
提交链（真正落库的那条链）零消费 ⇒ 系统能看见问题却治不了，时间差拖成债。
本闸做**静态声明面近似判据**：某判据模块的全部导出符号，若在提交链路径文件里
零命中 ⇒ 报 FAIL（WARN 级，不阻断，只报）。

判据
----
- **C1 提交链消费**：判据模块任一公开导出符号，在任一提交链文件的剥后代码里
  有 ≥1 次 `\\b符号\\b` 命中 ⇒ 视为「已有提交链消费」；否则 FAIL。
- **C2 注释不算命中**：先剥注释（`//` 行注释、`/* */` 块注释），再在剥后代码
  上做符号命中。注掉的调用处（保留 import）必须转红——注释里的符号不得算命中。
- **C3 存活侧留痕**：FAIL 模块必须指明它现在只活在哪一侧——列出提交链之外的
  import 点（`文件:行`）；全 lib 无任何消费方则明写「无任何消费方」。
- **C4 清单外候选检出**：扫 `lib/**/*.dart` 全部顶层公开声明，名字命中判据词根
  （词形边界规则，见 DISCOVERY_PATTERNS 注释理由）但不在判据模块清单内的文件
  ⇒ 输出「清单外候选」段，附「清单内 N / 检出 M / 清单外 M-N」计数。默认不影响
  rc；`--strict-discovery` 时 rc=1。
- **C5 基线登记**：基线内条目转「基线登记」并打印理由 + 到期日，不算 FAIL；
  缺 `reason`/`due`、reason 含 `TODO`、或基线登记了但当前清单已无该模块
  （基线腐烂）⇒ exit 2。
- **C8 哨兵防空转**：真实运行前先跑内置合成夹具（正确答案 FAIL）；判据若在夹具
  上报 PASS（探针恒真）⇒ 立刻 exit 1。

★ 已知局限（勿删，方法论实测教训）
------------------------------------
① 这是**声明面近似判据，不是调用图**：经 wrapper / 适配层间接消费的判据，在
   提交链文件里看不到直接符号 ⇒ 会被误判为零消费（假红）。
② 动态拼接调用（字符串拼符号名、反射、桥接通道）不可见 ⇒ 这类消费本闸判不到。
③ 判据模块清单是**人工定**的，首版只 4 个；靠 C4 discovery 臂防腐化，新出现的
   同类判据模块会落进「清单外候选」段提示人工归并。
④ 故首版只 WARN、禁升阻断：报红项须人工精核后再登记基线或补提交链消费，
   不得拿本闸读数直接驱动架构改动。
⑤ `strip_comments` 的字符串状态机只认单引号与双引号两种引号，**不处理转义引号
   （反斜杠转义的单引号）、三引号字符串、r 前缀原始串**；这类写法出现时注释边界
   可能判偏（假红 / 假绿各有可能）。它是声明面近似用的轻量词法剥离，不是完整
   Dart 词法器。
⑥ 性能：668 个扫描文件全库剥注释，冷启动 ~10 s、暖缓存 ~1.6 s。本闸是 WARN 级
   约定层守卫，接门禁后单轮 full（~1200 s）占比 <1%；冷启动尖峰不阻断收尾。

用法
----
    python tool/check_criterion_consumption.py                  # 仓库根默认，全量报告
    python tool/check_criterion_consumption.py --list           # 只列清单与读数
    python tool/check_criterion_consumption.py --root <影子树> # 负向对照指向影子树
    python tool/check_criterion_consumption.py --baseline tool/criterion_consumption_baseline.json
    python tool/check_criterion_consumption.py --update-baseline <路径>  # 只重算自己的 key
    python tool/check_criterion_consumption.py --json           # 机器可读输出
    python tool/check_criterion_consumption.py --strict-discovery  # 清单外候选 rc=1
    python tool/check_criterion_consumption.py --baseline tool/structure_declarations_baseline.json --strict-discovery
        # ↑ --strict-discovery 须配合 --baseline 使用：基线登记的模块仍需 --baseline 才不报 FAIL
    python tool/check_criterion_consumption.py --selftest       # 内置夹具自测

退出码
------
    0 = 通过（无新增违规；清单外候选默认不影响 rc）
    1 = 有新增违规 / 哨兵异常（判据恒真）/ --strict-discovery 检出清单外候选
    2 = 基线或清单完整性问题（基线非法、基线腐烂、模块文件缺失）

清单留痕：卡 T-20261215-03 §2.1。
"""
from __future__ import annotations

import argparse
import contextlib
import datetime
import io
import json
import os
import re
import shutil
import sys
import tempfile

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

# ── 判据模块清单（首版 4 个，人工定，卡面留痕 T-20261215-03 §2.1）──
CRITERION_MODULES = [
    "lib/services/quote_verifier.dart",
    "lib/services/evidence_in_chapter.dart",
    "lib/services/evidence_ref.dart",
    "lib/services/support_verdict.dart",
    # 2026-12-16 T-20261215-05 U2 评审纳清单（清单外候选 10 → 纳入本闸判据 3）
    "lib/services/cross_piece_review.dart",
    "lib/services/mastery_evidence.dart",
    "lib/services/memory_admission.dart",
]

# ── 提交链路径清单（首版 4 个，真正落库的那条链）──
CHAIN_FILES = [
    "lib/services/diagnosis_flow_handler.dart",
    "lib/services/diagnosis_service.dart",
    "lib/data/repositories/diagnosis_repository.dart",
    "lib/services/diagnosis_committer.dart",
]

# ── 清单外检出词根（C4）──
# ★ 必须用词形边界规则，不用宽松子串：子串口径实测会淹成噪声海——
#   `Ref` 会把 Reference* / Reflection* / Referenced* 全带进来；`Rate` 会把
#   PassRate* / Preference 带进来；`Check` 会把 *CheckInput 带进来。
# 规则：名字以词根结尾，或词根独立成词；Attribution 允许中缀（如
# DiagnosisAttributionKeyReader）。排除 `.g.dart` 生成物。
DISCOVERY_PATTERNS = [
    r"\w*Verdict$",          # *Verdict（ReviewVerdict / AdmissionVerdict …）
    r"\w*Judgement$",        # *Judgement（SupportJudgement …）
    r"\w*HitRate$",          # *HitRate（EvidenceHitRate …）
    r"\w*Verifier$",         # *Verifier
    r"\w*Checker$",          # *Checker
    r"\w*Attribution\w*",    # Attribution 允许中缀（DiagnosisAttributionKeyReader）
]
DISCOVERY_RE = re.compile("|".join("(?:%s)" % p for p in DISCOVERY_PATTERNS))

# ── 清单外候选分类豁免（2026-12-16 T-20261215-05 U2 评审，见
#    .ai/reports/2026-12-16-T-20261215-05-U2清单评审与报批稿底稿.md §2.2）──
# 只收「经逐条读码评审判定不属本闸判据类」的文件；每条必带分类理由。
# 加新条目须同评审报告，不得为凑绿（strict rc=0）顺手豁免。
DISCOVERY_EXEMPT = {
    "lib/data/repositories/edit_diff_event_repository.dart":
        "记录枚举（M2RecallVerdict）：R-009 只记不判，verdict 是教学交互结果如实记录（:27）",
    "lib/services/diagnosis_attribution_key.dart":
        "归因键读数器（DiagnosisAttributionKeyReader）：只读数不产判定；被 Attribution 中缀规则捞到（:10）",
    "lib/services/setting_library_service.dart":
        "用户裁决枚举（MergeVerdict keepA/keepB/keepBoth）：用户三选一，非代码判定（:21-22）",
    "lib/services/revisit_guardrail.dart":
        "留痕指标（RevisitGuardrailVerdict）：自述四硬隔离「只记不判」（:16-17）",
    "lib/services/verification_gate.dart":
        "旁路验证层（VerificationVerdict）：ADR-0014 旁路不写主判（:2）",
    "lib/services/p0_verify/arm_parity.dart":
        "P0 验证工具（ArmParityVerdict，I10 臂间对等闸）：不属产品诊断链",
    "lib/services/p0_verify/assertion.dart":
        "P0 验证工具（SentenceVerdict，M17b 断言粒度真源）：不属产品诊断链",
}

BASELINE_KEY = "criterion_consumption"
BASELINE_DUE_DAYS = 30

# 顶层声明正则（列 0 起；内部成员缩进不采，避免把类内嵌套类型误当导出符号）
RE_TYPE = re.compile(r"^(?:class|enum|mixin|extension|typedef)\s+([A-Za-z_]\w*)", re.M)
RE_FUNC = re.compile(
    r"^(?:[A-Za-z_][\w<>,?\[\].]*\s+)+([A-Za-z_]\w*)\s*\([^;{]*\)\s*(?:=>|\{)", re.M)
RE_VAR = re.compile(
    r"^(?:const|final)\s+(?:[A-Za-z_][\w<>,?\[\].]*\s+)?([A-Za-z_]\w*)\s*=", re.M)
RE_IMPORT = re.compile(r"^[ \t]*import[ \t]+['\"]([^'\"]+)['\"]", re.M)

# 函数名位上的控制 / 声明关键字，不算导出符号
FUNC_KEYWORDS = {
    "if", "for", "while", "switch", "return", "try", "catch", "else", "do",
    "throw", "new", "const", "final", "var", "void", "this", "super", "static",
    "get", "set", "operator", "async", "await", "class", "enum", "mixin",
    "typedef", "extension",
}


# ─────────────────────────── 注释剥离 ───────────────────────────

RE_BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.S)


def _blank_block_comment(m: re.Match) -> str:
    """块注释抹成空格，保留内部换行（行号不变）。"""
    return re.sub(r"[^\n]", " ", m.group(0))


def strip_comments(text: str) -> str:
    """剥离 `//` 行注释与 `/* */` 块注释；正确跳过字符串字面量。

    两阶段：① 正则抹掉块注释（保留换行）；② 逐行扫描，引号状态机护住字符串，
    字符串内部的 `//` 不算注释，注释里的引号不算字符串边界。行号结构不变。
    （C2 命门：注掉的调用处不得被算命中。）
    """
    text = RE_BLOCK_COMMENT.sub(_blank_block_comment, text)
    out = []
    for line in text.split("\n"):
        in_str = False
        quote = ""
        cut = len(line)
        i = 0
        while i < len(line):
            ch = line[i]
            if not in_str and ch in ("'", '"'):
                in_str = True
                quote = ch
            elif in_str and ch == quote:
                in_str = False
            elif not in_str and ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
                cut = i
                break
            i += 1
        out.append(line[:cut])
    return "\n".join(out)


# ─────────────────────────── 符号提取 ───────────────────────────

def extract_symbols(code: str) -> set:
    """解析模块顶层公开声明，返回导出符号集（入参须为剥后代码）。

    采：class / enum / mixin / extension / typedef、顶层函数、顶层非 `_` 开头的
    const/final 变量。私有 `_` 前缀一律排除；扩展方法名不单独算符号。
    """
    syms = set()
    for m in RE_TYPE.finditer(code):
        name = m.group(1)
        if not name.startswith("_"):
            syms.add(name)
    for m in RE_FUNC.finditer(code):
        name = m.group(1)
        if name.startswith("_") or name in FUNC_KEYWORDS:
            continue
        syms.add(name)
    for m in RE_VAR.finditer(code):
        name = m.group(1)
        if not name.startswith("_"):
            syms.add(name)
    return syms


# ─────────────────────────── 语料装载 ───────────────────────────

def _walk_dart(lib_root: str):
    for dirpath, _, files in os.walk(lib_root):
        for f in sorted(files):
            if f.endswith(".dart") and not f.endswith(".g.dart"):
                yield os.path.join(dirpath, f)


def _read(path: str) -> str:
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


def load_corpus(root: str) -> dict:
    """单遍装载 lib 全部 dart：{rel: {"raw": 原文, "code": 剥后代码}}。

    全库只读一遍、只剥一遍注释；消费判定 / 侧消费方 / discovery 共用这份缓存，
    避免每模块各扫一遍全库（实测 669 个 dart 文件，多遍重读会破 2s 预算）。
    """
    corpus = {}
    lib_root = os.path.join(root, "lib")
    for fp in _walk_dart(lib_root):
        rel = os.path.relpath(fp, root).replace(os.sep, "/")
        raw = _read(fp)
        corpus[rel] = {"raw": raw, "code": strip_comments(raw)}
    return corpus


def load_chain_texts(corpus: dict, chain_files: list) -> dict:
    """提交链文件剥后代码：{rel: stripped_text}。"""
    return {rel: corpus[rel]["code"] for rel in chain_files if rel in corpus}


def find_side_consumers(corpus: dict, module_rel: str, chain_set: set) -> list:
    """提交链之外的 import 点（`文件:行`）；不含模块自身与提交链文件。"""
    base = os.path.splitext(os.path.basename(module_rel))[0]
    consumers = []
    for rel, entry in corpus.items():
        if rel == module_rel or rel in chain_set:
            continue
        code = entry["code"]
        for m in RE_IMPORT.finditer(code):
            target = m.group(1)
            tgt_base = os.path.splitext(os.path.basename(target))[0]
            if tgt_base == base:
                ln = code[:m.start()].count("\n") + 1
                consumers.append("%s:%d" % (rel, ln))
    return sorted(consumers)


# ─────────────────────────── 判定谓词与哨兵 ───────────────────────────

def predicate_consumed(symbols: set, chain_texts: dict) -> bool:
    """真判据：任一符号在任一提交链文件剥后代码里有 ≥1 词边界命中。"""
    for sym in symbols:
        pat = re.compile(r"\b" + re.escape(sym) + r"\b")
        for text in chain_texts.values():
            if pat.search(text):
                return True
    return False


def sentinel_check(probe=None) -> bool:
    """C8 哨兵：内置夹具正确答案必须 FAIL。

    probe 可替换判定函数（自测臂 6 用恒真 lambda）；返回 True = 哨兵正常，
    False = 判据恒真、脚本空转。
    """
    symbols = {"ProbeVerdict"}
    consumed = probe(symbols, {}) if probe else predicate_consumed(symbols, {})
    return not consumed


# ─────────────────────────── 单模块评估 ───────────────────────────

def evaluate_module(corpus: dict, module_rel: str, chain_set: set,
                    chain_texts: dict) -> dict:
    entry = corpus.get(module_rel)
    if entry is None:
        return {"module": module_rel, "missing": True, "symbols": [],
                "consumed": False, "hits": {}, "consumers": []}
    symbols = extract_symbols(entry["code"])
    hits = {}
    for sym in sorted(symbols):
        pat = re.compile(r"\b" + re.escape(sym) + r"\b")
        total = 0
        for rel, text in chain_texts.items():
            total += len(pat.findall(text))
        if total:
            hits[sym] = total
    consumers = find_side_consumers(corpus, module_rel, chain_set)
    return {
        "module": module_rel,
        "missing": False,
        "symbols": sorted(symbols),
        "consumed": bool(hits),
        "hits": hits,
        "consumers": consumers,
    }


def discovery_scan(corpus: dict, in_list_basenames: set) -> list:
    """清单外候选：lib 顶层声明命中词根、但不在判据清单内的文件。"""
    out = []
    for rel, entry in corpus.items():
        if rel in DISCOVERY_EXEMPT:
            continue
        base = os.path.splitext(os.path.basename(rel))[0]
        symbols = extract_symbols(entry["code"])
        matched = sorted(s for s in symbols if DISCOVERY_RE.match(s))
        if matched:
            out.append({
                "file": rel,
                "in_list": base in in_list_basenames,
                "symbols": matched,
            })
    return out


# ─────────────────────────── 基线读写 ───────────────────────────

def _baseline_container(base: dict) -> dict:
    return base.setdefault("checks", {}).setdefault(BASELINE_KEY, {})


def validate_baseline(base: dict, manifest_basenames: set) -> list:
    """返回基线问题列表（空 = 合法）。"""
    problems = []
    own = _baseline_container(base)
    modules = own.get("modules", {})
    for mod_base, meta in modules.items():
        reason = (meta or {}).get("reason")
        due = (meta or {}).get("due")
        if not reason or not str(reason).strip():
            problems.append("基线条目 %s 缺 reason（豁免必带精核依据）" % mod_base)
        elif "TODO" in str(reason):
            problems.append("基线条目 %s reason 仍含 TODO（须人工精核后再登记）" % mod_base)
        if not due or not str(due).strip():
            problems.append("基线条目 %s 缺 due（到期日）" % mod_base)
        if mod_base not in manifest_basenames:
            problems.append("基线条目 %s 已不在当前判据清单内（基线腐烂，须重生成）" % mod_base)
    return problems


def update_baseline(path: str, results: list) -> None:
    """只重算并写自己的 key；其余 key 原样保留；原子写（临时文件 + replace）。"""
    base = {}
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as fh:
                base = json.load(fh)
        except (json.JSONDecodeError, OSError):
            base = {}
    due = (datetime.date.today() + datetime.timedelta(days=BASELINE_DUE_DAYS)).isoformat()
    modules = {}
    for r in results:
        base_name = os.path.splitext(os.path.basename(r["module"]))[0]
        modules[base_name] = {
            "verdict": "zero_chain_consumption",
            "consumers": r["consumers"],
            "reason": "TODO: <待精核理由>",
            "due": due,
        }
    _baseline_container(base)["modules"] = modules

    tmp_fd, tmp_path = tempfile.mkstemp(
        dir=os.path.dirname(os.path.abspath(path)), suffix=".tmp")
    try:
        with os.fdopen(tmp_fd, "w", encoding="utf-8") as fh:
            json.dump(base, fh, ensure_ascii=False, indent=1)
        os.replace(tmp_path, path)
    except BaseException:
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
        raise


# ─────────────────────────── 主流程 ───────────────────────────

def run(root: str, baseline: str | None, update_baseline_path: str | None,
        as_json: bool, list_only: bool, strict_discovery: bool,
        modules: list | None = None, chain_files: list | None = None) -> int:
    # C8 哨兵：真实运行前先验判据不恒真
    if not sentinel_check():
        print("哨兵异常：判据恒真，脚本空转")
        return 1

    modules = modules or CRITERION_MODULES
    chain_files = chain_files or CHAIN_FILES

    lib_root = os.path.join(root, "lib")
    if not os.path.isdir(lib_root):
        print("FAIL 找不到 lib/ 目录：%s（须在 yuesheng-flutter/ 下运行或 --root 指向仓库根）" % lib_root)
        return 2

    corpus = load_corpus(root)
    chain_set = set(chain_files)
    chain_texts = load_chain_texts(corpus, chain_files)
    manifest_basenames = {os.path.splitext(os.path.basename(m))[0] for m in modules}

    # 模块文件缺失 / 符号集为空 ⇒ 不空转放行（exit 1）
    results = []
    for rel in modules:
        r = evaluate_module(corpus, rel, chain_set, chain_texts)
        results.append(r)
        if r["missing"]:
            print("FAIL 判据模块文件缺失：%s" % rel)
            return 1
        if not r["symbols"]:
            print("FAIL 判据模块 %s 符号集为空（正则或文件结构变化，先人工核实）" % rel)
            return 1

    # 基线装载与校验
    base = None
    registered = {}
    if baseline and os.path.exists(baseline):
        try:
            with open(baseline, encoding="utf-8") as fh:
                base = json.load(fh)
        except json.JSONDecodeError as e:
            print("FAIL 基线 JSON 非法：%s" % e)
            return 2
        problems = validate_baseline(base, manifest_basenames)
        if problems:
            for p in problems:
                print("FAIL [基线] %s" % p)
            return 2
        registered = _baseline_container(base).get("modules", {})

    if update_baseline_path:
        update_baseline(update_baseline_path, results)
        print("基线已更新：%s（modules=%d；reason 为 TODO 占位，须人工精核）"
              % (update_baseline_path, len(results)))
        return 0

    # C4 discovery
    discovered = discovery_scan(corpus, manifest_basenames)
    out_list = [d for d in discovered if not d["in_list"]]

    if list_only or as_json:
        payload = {
            "modules": [
                {
                    "module": r["module"],
                    "symbols": r["symbols"],
                    "consumed": r["consumed"],
                    "hits": r["hits"],
                    "consumers": r["consumers"],
                    "registered": os.path.splitext(os.path.basename(r["module"]))[0] in registered,
                } for r in results
            ],
            "discovery": {
                "in_list": len(discovered) - len(out_list),
                "matched": len(discovered),
                "out_list": len(out_list),
                "candidates": out_list,
            },
        }
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=1))
        else:
            print("── check A · 判据-消费闸 清单读数 ──")
            for r in results:
                mark = "已消费" if r["consumed"] else "★零消费"
                print("  [%s] %s" % (mark, r["module"]))
                print("       导出符号：%s" % ", ".join(r["symbols"]) or "—")
                print("       侧消费方：%s" % ("; ".join(r["consumers"]) or "无任何消费方"))
            print("  discovery：清单内 %d / 检出 %d / 清单外 %d"
                  % (len(discovered) - len(out_list), len(discovered), len(out_list)))
            for d in out_list:
                print("    清单外候选：%s → %s" % (d["file"], ", ".join(d["symbols"])))
        return 1 if (out_list and strict_discovery) else 0

    # 文本报告
    failures = []
    print("── check A · 判据-消费闸（判据-消费分离）──")
    for r in results:
        base_name = os.path.splitext(os.path.basename(r["module"]))[0]
        if base_name in registered:
            meta = registered[base_name]
            print("  [基线登记] %s" % r["module"])
            print("       理由：%s" % meta.get("reason", "<无>"))
            print("       到期日：%s" % meta.get("due", "<无>"))
            continue
        if r["consumed"]:
            print("  [OK] %s 提交链已有符号消费：%s"
                  % (r["module"], ", ".join("%s×%d" % (k, v) for k, v in r["hits"].items())))
        else:
            failures.append(r)
            print("  [FAIL] %s 提交链零消费" % r["module"])
            if r["consumers"]:
                print("       └ 现在只活在读侧（提交链之外 import 点）：%s"
                      % "; ".join(r["consumers"]))
            else:
                print("       └ 全 lib 无任何消费方")

    print("")
    print("  discovery：清单内 %d / 检出 %d / 清单外 %d"
          % (len(discovered) - len(out_list), len(discovered), len(out_list)))
    for d in out_list:
        print("    清单外候选：%s → %s" % (d["file"], ", ".join(d["symbols"])))

    if failures:
        print("")
        print("FAIL（%d 个判据模块零提交链消费；WARN 级，不阻断，须人工精核）" % len(failures))
        return 1
    if out_list and strict_discovery:
        print("")
        print("FAIL（--strict-discovery：检出 %d 个清单外候选判据模块，须归并清单或裁正典）"
              % len(out_list))
        return 1
    registered_n = sum(
        1 for r in results
        if os.path.splitext(os.path.basename(r["module"]))[0] in registered)
    if registered_n:
        # 基线登记态：登记项仍是零提交链消费，只是被止血豁免；不得用「已消费」
        # 一句话盖住，否则读报告的人会误以为判据已进提交链。
        print("PASS（基线登记 %d 个：这 %d 个仍零提交链消费，见上「基线登记」段与"
              "到期日；未登记模块均已消费）" % (registered_n, registered_n))
    else:
        print("PASS：判据模块在提交链均有消费。")
    return 0


# ─────────────────────────── 自测夹具 ───────────────────────────

def _selftest_make_root(tmp: str) -> str:
    """建迷你仓库夹具：lib/services 下两个判据样例模块 + 两个提交链样例文件。"""
    root = os.path.join(tmp, "mini_repo")
    lib = os.path.join(root, "lib", "services")
    os.makedirs(lib)

    # 模块 A：公开符号 ProbeVerdict / probeCheck
    with open(os.path.join(lib, "probe_verifier.dart"), "w", encoding="utf-8") as fh:
        fh.write(
            "enum ProbeVerdict { ok, bad }\n"
            "class ProbeCheck { const ProbeCheck(this.v); final ProbeVerdict v; }\n"
            "ProbeCheck probeCheck(String x) => ProbeCheck(ProbeVerdict.ok);\n"
        )
    # 模块 B：公开符号 LonelyVerdict（零消费）
    with open(os.path.join(lib, "lonely_verdict.dart"), "w", encoding="utf-8") as fh:
        fh.write("enum LonelyVerdict { alone }\n")
    # 模块 C：公开符号 NewbieVerdict（零消费，未入基线 ⇒ 新增违规必须红）
    with open(os.path.join(lib, "newbie_verdict.dart"), "w", encoding="utf-8") as fh:
        fh.write("enum NewbieVerdict { fresh }\n")
    # 提交链样例文件
    with open(os.path.join(lib, "chain_handler.dart"), "w", encoding="utf-8") as fh:
        fh.write("// chain handler\n")
    return root


def _selftest_write_chain(root: str, body: str) -> None:
    fp = os.path.join(root, "lib", "services", "chain_handler.dart")
    with open(fp, "w", encoding="utf-8") as fh:
        fh.write(body)


def selftest() -> int:
    """九臂自测；逐臂打印 case | 期望 | 实际 | PASS/FAIL，全绿 rc=0。"""
    tmp = tempfile.mkdtemp(prefix="ys_cc_")
    rows = []
    fixture_modules = [
        "lib/services/probe_verifier.dart",
        "lib/services/lonely_verdict.dart",
        "lib/services/newbie_verdict.dart",
    ]
    subset_modules = fixture_modules[:2]
    fixture_chain = ["lib/services/chain_handler.dart"]
    try:
        root = _selftest_make_root(tmp)
        chain_set = set(fixture_chain)

        # 臂 ①：被消费的模块 ⇒ PASS（链文件真实使用符号）
        _selftest_write_chain(root,
            "import 'probe_verifier.dart';\n"
            "final _p = probeCheck('x');\n")
        corpus = load_corpus(root)
        chain_texts = load_chain_texts(corpus, fixture_chain)
        r1 = evaluate_module(corpus, fixture_modules[0], chain_set, chain_texts)
        rows.append(("①被消费模块 PASS", "PASS", "PASS" if r1["consumed"] else "FAIL",
                     r1["consumed"]))

        # 臂 ②：零消费模块 ⇒ FAIL
        r2 = evaluate_module(corpus, fixture_modules[1], chain_set, chain_texts)
        rows.append(("②零消费模块 FAIL", "FAIL", "PASS" if r2["consumed"] else "FAIL",
                     not r2["consumed"]))

        # 臂 ③：注掉调用处（保留 import）⇒ 必须转 FAIL（C2 命门）
        _selftest_write_chain(root,
            "import 'probe_verifier.dart';\n"
            "// final _p = probeCheck('x');\n")
        corpus3 = load_corpus(root)
        chain_texts3 = load_chain_texts(corpus3, fixture_chain)
        r3 = evaluate_module(corpus3, fixture_modules[0], chain_set, chain_texts3)
        rows.append(("③注释掉调用处转 FAIL", "FAIL", "PASS" if r3["consumed"] else "FAIL",
                     not r3["consumed"]))

        # 臂 ④a：基线带 reason+due ⇒ 登记，不算 FAIL（rc=0）
        _selftest_write_chain(root,
            "import 'probe_verifier.dart';\n"
            "final _p = probeCheck('x');\n")
        base_dir = os.path.join(tmp, "base")
        os.makedirs(base_dir)
        base_path = os.path.join(base_dir, "baseline.json")
        due = (datetime.date.today() + datetime.timedelta(days=30)).isoformat()
        with open(base_path, "w", encoding="utf-8") as fh:
            json.dump({"checks": {BASELINE_KEY: {"modules": {
                "lonely_verdict": {"reason": "精核：仅读侧展示，提交链暂不消费", "due": due}
            }}}}, fh, ensure_ascii=False)
        buf4a = io.StringIO()
        with contextlib.redirect_stdout(buf4a):
            rc4a = run(root, baseline=base_path, update_baseline_path=None,
                       as_json=False, list_only=False, strict_discovery=False,
                       modules=subset_modules, chain_files=fixture_chain)
        out4a = buf4a.getvalue()
        ok4a = (rc4a == 0
                and "[基线登记] lib/services/lonely_verdict.dart" in out4a
                and "PASS（基线登记 1 个：" in out4a
                and "PASS：判据模块在提交链均有消费。" not in out4a)
        rows.append(("④a基线 reason+due 转登记", "rc=0", "rc=%d" % rc4a, ok4a))

        # 臂 ④b：基线缺 reason ⇒ exit 2
        bad_path = os.path.join(base_dir, "bad.json")
        with open(bad_path, "w", encoding="utf-8") as fh:
            json.dump({"checks": {BASELINE_KEY: {"modules": {
                "lonely_verdict": {"due": due}
            }}}}, fh, ensure_ascii=False)
        rc4b = run(root, baseline=bad_path, update_baseline_path=None,
                   as_json=False, list_only=False, strict_discovery=False,
                   modules=subset_modules, chain_files=fixture_chain)
        rows.append(("④b基线缺 reason ⇒ exit 2", "rc=2", "rc=%d" % rc4b, rc4b == 2))

        # 臂 ⑤：模块文件缺失 ⇒ exit 1（不空转放行）
        missing_modules = fixture_modules + ["lib/services/missing_verdict.dart"]
        rc5 = run(root, baseline=None, update_baseline_path=None,
                  as_json=False, list_only=False, strict_discovery=False,
                  modules=missing_modules, chain_files=fixture_chain)
        rows.append(("⑤模块文件缺失 ⇒ exit 1", "rc=1", "rc=%d" % rc5, rc5 == 1))

        # 臂 ⑥：探针恒真哨兵臂 ⇒ 哨兵异常 rc=1
        sentinel_ok = sentinel_check(probe=lambda syms, texts: True)
        rows.append(("⑥探针恒真 ⇒ 哨兵异常 rc=1", "rc=1",
                     "rc=%d" % (1 if not sentinel_ok else 0), not sentinel_ok))

        # 臂 ⑦（C7 存量登记 / 新增即红）：基线只登记 lonely，newbie 未入基线 ⇒
        # rc=1；lonely 显示基线登记，newbie 必须仍 FAIL。
        buf7 = io.StringIO()
        with contextlib.redirect_stdout(buf7):
            rc7 = run(root, baseline=base_path, update_baseline_path=None,
                      as_json=False, list_only=False, strict_discovery=False,
                      modules=fixture_modules, chain_files=fixture_chain)
        out7 = buf7.getvalue()
        ok7 = (rc7 == 1
               and "[基线登记] lib/services/lonely_verdict.dart" in out7
               and "[FAIL] lib/services/newbie_verdict.dart" in out7)
        rows.append(("⑦存量登记/新增即红", "rc=1", "rc=%d" % rc7, ok7))

        # 臂 ⑧（A3 · --update-baseline 主流程）：走 run() 入口落基线，文件真落、
        # json 可读回、modules 键含全部夹具模块、reason 为 TODO 占位、due 非空。
        ub_path = os.path.join(base_dir, "update_baseline.json")
        rc8 = run(root, baseline=None, update_baseline_path=ub_path,
                  as_json=False, list_only=False, strict_discovery=False,
                  modules=fixture_modules, chain_files=fixture_chain)
        ok8 = rc8 == 0 and os.path.exists(ub_path)
        if ok8:
            with open(ub_path, encoding="utf-8") as fh:
                data8 = json.load(fh)
            own8 = data8.get("checks", {}).get(BASELINE_KEY, {}).get("modules", {})
            ok8 = (set(own8) == {"probe_verifier", "lonely_verdict", "newbie_verdict"}
                   and all(m.get("reason", "").startswith("TODO:") and m.get("due")
                           for m in own8.values()))
        rows.append(("⑧update-baseline 主流程落盘", "rc=0", "rc=%d" % rc8, ok8))

        # 臂 ⑨（分类豁免表）：词根命中的豁免文件不进 discovery 候选；豁免表外
        # 的词根命中（newbie_verdict）仍照旧检出（负向臂，防豁免遮蔽全局）。
        exempt_rel = "lib/services/exempt_verdict.dart"
        with open(os.path.join(root, "lib", "services", "exempt_verdict.dart"),
                  "w", encoding="utf-8") as fh:
            fh.write("enum ExemptVerdict { demo }\n")
        DISCOVERY_EXEMPT[exempt_rel] = "自测夹具：分类豁免示例"
        try:
            corpus9 = load_corpus(root)
            in_list9 = {"probe_verifier"}
            found9 = {d["file"] for d in discovery_scan(corpus9, in_list9)}
            ok9 = (exempt_rel not in found9
                   and "lib/services/newbie_verdict.dart" in found9)
        finally:
            DISCOVERY_EXEMPT.pop(exempt_rel, None)
        rows.append(("⑨分类豁免不进候选且豁免外仍检出", "PASS",
                     "PASS" if ok9 else "FAIL", ok9))

        print("── check A · --selftest 臂表 ──")
        all_ok = True
        for case, expect, actual, ok in rows:
            all_ok = all_ok and ok
            print("  %s | 期望 %s | 实际 %s | %s"
                  % (case, expect, actual, "PASS" if ok else "FAIL"))
        print("自测判定：%s" % ("PASS（全绿）" if all_ok else "FAIL（有臂未过）"))
        return 0 if all_ok else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    ap = argparse.ArgumentParser(description="check A · 判据-消费闸（T-20261215-03 §2.1）")
    ap.add_argument("--root", default=None, help="仓库根（默认=脚本所在目录的父目录）")
    ap.add_argument("--baseline", default=None, help="基线 JSON 路径（豁免表）")
    ap.add_argument("--update-baseline", default=None, help="只重算并写入自己的 key（原子写）")
    ap.add_argument("--json", action="store_true", help="机器可读输出")
    ap.add_argument("--list", action="store_true", help="只列清单与读数")
    ap.add_argument("--strict-discovery", action="store_true",
                    help="清单外候选检出时 rc=1")
    ap.add_argument("--selftest", action="store_true", help="内置夹具自测")
    args = ap.parse_args()

    if args.selftest:
        return selftest()

    root = args.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    return run(root, baseline=args.baseline, update_baseline_path=args.update_baseline,
               as_json=args.json, list_only=args.list,
               strict_discovery=args.strict_discovery)


if __name__ == "__main__":
    sys.exit(main())
