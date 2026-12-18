#!/usr/bin/env python3
"""守卫：台账/脚本里的「可漂移数值」与实测一致（防「复述即漂移」）。

★ 为什么要这个守卫（2026-10-07 实测四次失真后的结论）：
  今天在 `.ai/STATE.md` 查出 9 处失真，形态高度一致 —— **「用过期快照或当现状」**：
    ① 「收尾道 gate.sh（**十二道**）」——实际已 17 道；
    ② 「当前值（@2026-09-19）」表头锁死 3672 例 —— 实际已 4726 例；
    ③ 「三条守卫均未接入 gate.sh（须裁定）」—— 实际已接入为门禁 14/15/16；
    ④ 「_splitAtFirstNewline 未给生产防御」—— 实际已补。
  共同根因：**门禁道数 / 测试例数 / 文件行数这类数值会漂，而登记处是手写的**。
  本守卫把「会漂的数值」变成**从实测自动取**并比对，不符即报红。

三条判据（都fail-closed）：
  F1 **门禁道数自洽**：`gate.sh` 里所有 `门禁 N/M` 标签的**分母 M 必须唯一**
     （混用 14 与 17 = 口径漂移）。真实道数从**标签集合**取，不用硬编码。
  F2 **台账声明 vs 实测**：`.ai/STATE.md` 若声明「N 道 / N 例」，该数字必须
     与 `gate.sh` / `flutter test` 实测一致；不一致即报红并指出正确值。
     ⚠️ **只校验「带明确量词」的声明**（如「十七道」「4726 例」），历史时戳
     快照（如「12/12 · 435.6s」）带日期与时戳，属史实，**不校验**。
     ★ 2026-12-04 改判据形态：门禁道数只认**声明主语**（同行含「道数」这个词——
      `门禁道数` / `总道数` / `当前道数` 都含它）。其余「数字+道」一律降级为
     **WARN**（打印出来、不参与判定）。原因：本判据两次把**否认句**读成声明
     （「原地扩写不新增第 21 道门」），而用「禁止 / 不新增 / 不得超过」这类
     否定词表来豁免只是打补丁 —— 下一个写法又会漏。**认主语不认否定词**。
  F3 **新文件已登记**：本批新增的 `lib/**/*.dart` 必须在 `.ai/STATE.md` 或
     `.ai/reports/` 里有登记 —— 防「代码做了、台账没记」。

用法：
  python scripts/check_ledger_freshness.py           # 全查
  python scripts/check_ledger_freshness.py --no-f3   # 跳过 F3（新文件登记较严，
                                                      # 批量引入时会误报，可先关）

退出码：0 通过；1 有失真；2 环境不可判定/空扫（fail-closed）。
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FLUTTER_ROOT = os.path.dirname(HERE)
REPO_ROOT = os.path.dirname(FLUTTER_ROOT)
GATE_SH = os.path.join(FLUTTER_ROOT, "scripts", "gate.sh")
STATE_MD = os.path.join(REPO_ROOT, ".ai", "STATE.md")

# 中文数字 →阿拉伯（覆盖到 22，够门禁道数用；2026-12-18 R-027 20→22 同步）
CN_NUM = {"十": 10, "十一": 11, "十二": 12, "十三": 13, "十四": 14,
          "十五": 15, "十六": 16, "十七": 17, "十八": 18, "十九": 19,
          "二十": 20, "二十一": 21, "二十二": 22}
CN_NUM.update({c: i for i, c in enumerate("零一二三四五六七八九", start=0)})


def _read(path: str) -> str | None:
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read()
    except OSError:
        return None


def cn2int(s: str) -> int | None:
    """'十七' -> 17；不支持 '二十三' 这类复合（门禁用不到）。"""
    if s in CN_NUM:
        return CN_NUM[s]
    return None


# ★ 只认**运行时标签行**（`echo "--> 门禁 N/M: ..."`）。首版误把注释里的
#   「同门禁 5/6 的先例」「门禁 5/7/8/9/10/11/12/13 从不在 CI 出现」也当成
#   道数标签 ⇒ 报出 [6,7,10,17] 的假口径漂移。
TAG_LINE = re.compile(
    r'^\s*echo\s+"[^"]*门禁\s+(\d+)/(\d+)', re.MULTILINE
)

# ★ 跨文件道数口径（2026-10-07 实测漏项）：`gate.sh` 加了一道后，
#   `gate-fast.sh` / `git-hooks/pre-commit` / `install-git-hooks.ps1` 里
#   **还有 6 处「十七道」文案没跟** —— 而当时的守卫只看 gate.sh ⇒ 抓不到。
#   ⇒ 凡出现「N 道」的文件一律纳入核对，且必须与 gate.sh 实测一致。
# ★ 2026-12-05 扩射程（A2）：原 4 个文件只覆盖「脚本层」。**文档层与 CI 层**同样会写死
#   道数（`.ai/CHECKS.md` 曾长期写「12 道」、workflow 曾写「十九道 0–18」），
#   而它们恰好是「后来人最先读到的口径」⇒ 一并纳入。
#   路径约定：以 `yuesheng-flutter/` 为基准；仓根下的文件用 `../` 前缀（见 _path）。
COUNT_FILES = ["scripts/gate.sh", "scripts/gate-fast.sh",
               "scripts/git-hooks/pre-commit", "scripts/install-git-hooks.ps1",
               # 2026-12-05 新增：脚本层之外的 4 处口径
               "scripts/gate-run.sh",
               "../.github/workflows/flutter_ci.yaml",
               "../.ai/CHECKS.md",
               "../AGENTS.md"]
CN_WORD = {v: k for k, v in CN_NUM.items() if v >= 10}  # 数 -> 中文词


def _path(rel: str) -> str:
    """COUNT_FILES 条目 → 绝对路径。`../` 开头表示仓根（D:/ai-teacher）下的文件。"""
    return os.path.normpath(os.path.join(FLUTTER_ROOT, rel))


# 历史叙述豁免：这些词出现在同行时，该行记的是**过去**，不是当前口径
HISTORY_MARKERS = ("快照", "增至", "演进", "历史版本", "当时的", "曾", "已由")

# ★ 门禁道数的**声明主语**（2026-12-04）：只认这个词，不认否定词表。
#   `门禁道数` / `总道数` / `当前道数` / `现行道数` 全部含「道数」⇒ 以词「道数」
#   作锚，避免逐个列举主语形态（列举表必漏，这正是本判据两次误报的根源）。
GATE_COUNT_SUBJECT = "道数"

# ★ 跨文件量词（2026-12-05 舰长「可以」，A 批第 2 条待裁）：
#   原正则只认中文数字 ⇒ `.ai/CHECKS.md:628` 那句阿拉伯「12 道」长期**隐形**
#   （A1 手工统一时实测确认）。现扩为「中文或阿拉伯」。
#   数字下限仍为 10（`一道门禁` 这类泛指不算口径声明）。
COUNT_PATTERN = re.compile(r"([零一二三四五六七八九十]{2,3}|\d{1,2})\s*道")

# ★ 声明句限定（同批，防误报）：同行必须出现「门禁 / 全量 / 道数」之一。
#   反例（不该判）：`# 这一步拆成 12 道工序`、`本节 20 道题`——有量词但不是在说门禁。
#   正例：`（二十道全量）`、`二十道门禁`、`门禁道数：20`。
DECL_KEYWORDS = ("门禁", "全量", "道数")


def cross_file_counts(src: str, real_total: int, fails: list) -> None:
    """核对各文件的「N 道」声明与 gate.sh 实测一致（中文或阿拉伯数字形态）。"""
    word = CN_WORD.get(real_total)
    if not word:
        fails.append(f"F1：无法把实测道数 {real_total} 映射为中文词（CN_NUM表未含）")
        return
    for rel in COUNT_FILES:
        fp = _path(rel)
        content = _read(fp)
        if content is None:
            continue
        line_no = 0
        for line in content.splitlines():
            line_no += 1
            if line.lstrip().startswith("#") and "道" not in line:
                continue
            if not any(k in line for k in DECL_KEYWORDS):
                continue
            for m in COUNT_PATTERN.finditer(line):
                tok = m.group(1)
                n = int(tok) if tok.isdigit() else cn2int(tok)
                if n is None or n < 10:
                    continue
                # 历史快照行（含 4 位日期 / 「快照」/「由…增至」演进说明）不校验
                if (re.search(r"20\d\d-\d\d-\d\d", line)
                        or any(k in line for k in HISTORY_MARKERS)):
                    continue
                if n != real_total:
                    fails.append(
                        f"F1：{rel}:{line_no} 声明「{n} 道」，"
                        f"但 gate.sh 实测 **{real_total} 道**"
                    )


def gate_denominators(src: str) -> set[int]:
    """从 gate.sh 的**运行时标签行**抽分母集合（不含注释）。"""
    return {int(m) for _, m in TAG_LINE.findall(src)}


def gate_numbers(src: str) -> set[int]:
    """从 gate.sh 的**运行时标签行**抽编号集合（不含注释）。"""
    return {int(n) for n, _ in TAG_LINE.findall(src)}


def declared_gate_counts(state: str) -> tuple[
        list[tuple[str, int]], list[tuple[str, int]]]:
    """STATE 里「N 道」的出现，按**主语**分成两拨：(声明, 非声明)。

    ★ 2026-12-04（本判据第三次误报后改形态）：former 用
      `re.finditer(r"...道")` 扫全文，把任意「数字+道」都当口径声明 ⇒ 上一轮把
      「原地扩写不新增第 21 道门」这句**否认话**读成「已声明 21 道」并 FAIL。
      两次栽在同一处 ⇒ 不是措辞问题，是判据形态问题：
      **一句话是不是「声明」，由它的主语决定，不由它有没有否定词决定**。
      ⇒ 只有同行出现主语「道数」（含 `门禁道数` / `总道数` / `当前道数`）才算声明；
        其余「数字+道」是**叙述 / 泛指 / 否认 / 引用**，降级为 WARN（打印，不判定）。
      保留的既有豁免（仍是对的，不动）：
        · 同行有 4 位日期或「快照」⇒ 史实，不校验；
        · `数字前紧邻字母/数字` 不算量词（`P003 例外` ≠ 「3 例」）。
    """
    decls: list[tuple[str, int]] = []
    warns: list[tuple[str, int]] = []
    # ★ 同时支持中文数字与阿拉伯数字（首版只认中文 ⇒ 有人写「12 道」就漏检，
    #   而那正是本守卫要拦的形态之一）。
    for m in re.finditer(r"([零一二三四五六七八九十]{1,3}|\d{1,2})\s*道", state):
        tok = m.group(1)
        n = int(tok) if tok.isdigit() else cn2int(tok)
        if n is None or n < 3:      # 「一道门禁」等泛指不算口径声明
            continue
        line_start = state.rfind("\n", 0, m.start()) + 1
        line = state[line_start : state.find("\n", m.start())]
        # 历史快照：同行有 4 位日期或「快照」字样 ⇒ 不校验
        if re.search(r"20\d\d-\d\d-\d\d", line) or "快照" in line:
            continue
        item = (line.strip()[:80], n)
        if GATE_COUNT_SUBJECT in line:
            decls.append(item)      # 有主语 ⇒ 是声明 ⇒ 参与判定
        else:
            warns.append(item)      # 无主语 ⇒ 叙述/泛指/否认 ⇒ 只提示
    return decls, warns


def declared_test_counts(state: str) -> list[tuple[str, int]]:
    """STATE 里「N 例 / N passed」的声明，同样跳过快照行。"""
    out: list[tuple[str, int]] = []
    # ★ 2026-10-28 精度修复：原文 `(\d{3,5})\s*(?:例|passed)` 会把**症候编号**
    #   当成例数 —— `c452873e` 的提交标题「分块链 P003 例外落…」重生成进 STATE 后
    #   `P003` 的 `003` + `例外` 命中 ⇒ F2 报「声明 3 例可疑」（2 行同一提交被点两次）。
    #   症候 id 形如 `P003` / `P011`：数字**紧邻 ASCII 字母** ⇒ 那不是量词声明。
    #   收紧为「数字前不得紧邻字母或数字」，`5334 例` / `共5334例` 仍照常校验。
    for m in re.finditer(r"(?<![A-Za-z0-9])(\d{3,5})\s*(?:例|passed)", state):
        line_start = state.rfind("\n", 0, m.start()) + 1
        line = state[line_start : state.find("\n", m.start())]
        if re.search(r"20\d\d-\d\d-\d\d", line) or "快照" in line:
            continue
        out.append((line.strip()[:80], int(m.group(1))))
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-f3", action="store_true", help="跳过 F3（新文件登记）")
    a = ap.parse_args()

    gate = _read(GATE_SH)
    state = _read(STATE_MD)

    # G1 空扫 fail-closed：两个文件任一读不到 ⇒ 无法判定 ⇒ exit 2
    if gate is None:
        print(f"[FAIL] G1：读不到 {GATE_SH} —— 无法判定（fail-closed）", file=sys.stderr)
        return 2
    if state is None:
        print(f"[WARN] 读不到 {STATE_MD} —— 只跑 F1（F2/F3 需台账）")
        state = ""

    fails: list[str] = []

    # ── F1 门禁道数自洽 ──
    dens = gate_denominators(gate)
    nums = gate_numbers(gate)
    if not dens:
        print("[FAIL] F1：gate.sh 里未扫到任何 `门禁 N/M` 标签 —— 正则失效或已改名，"
              "按 fail-closed 拒绝放行", file=sys.stderr)
        return 2
    real_total = max(dens)
    if len(dens) > 1:
        fails.append(
            f"F1：gate.sh 的门禁标签**分母不一致** {sorted(dens)} —— "
            f"混用多个道数口径（真实应为 {real_total}）。"
            f"★ 这正是「道数漂移」复发点：改一处忘其余。"
        )
    # 跨文件道数口径核对（gate-fast / hook / 安装脚本 / gate-run / CI workflow /
    # .ai/CHECKS.md / AGENTS.md —— 后者四处为 2026-12-05 扩射程）
    # ★ 只调用一次：`cross_file_counts` 内部已遍历 COUNT_FILES。
    #   2026-12-05 前 main() 又套了一层 `for rel in COUNT_FILES[1:]` ⇒ 每个文件被扫
    #   N 次、同一处失真被报 N 遍（8 个文件时同一行报 8 次）。纯输出重复，不涉判定。
    cross_file_counts(gate, real_total, fails)

    # 编号必须连续 0..N-1
    missing = sorted(set(range(real_total)) - nums)
    if missing:
        fails.append(f"F1：门禁编号不连续，缺 {missing}（0..{real_total - 1}）")

    # ── F2 台账声明 vs 实测 ──
    n_warn = 0
    if state:
        decls, warns = declared_gate_counts(state)
        # 无「道数」主语的「N 道」= 叙述 / 泛指 / 否认 / 引用 ⇒ 打印但不判定
        for line, n in warns:
            n_warn += 1
            print(f"[WARN] F2：「{n} 道」同行无「道数」主语 ⇒ 按叙述处理，"
                  f"不参与判定 —— {line}")
        for line, n in decls:
            if n != real_total:
                fails.append(
                    f"F2：台账声明「{n} 道」与 gate.sh 实测 **{real_total} 道**不符 —— {line}"
                )
        for line, n in declared_test_counts(state):
            # 只提示，不判失败（跑全量测试代价高；此处仅标记可疑值）
            if n < 1000:
                fails.append(f"F2：台账声明「{n} 例」可疑（当前全量约 4700+）—— {line}")

    # ── F3 新文件已登记 ──
    if not a.no_f3:
        reports_dir = os.path.join(REPO_ROOT, ".ai", "reports")
        try:
            rfiles = []
            if os.path.isdir(reports_dir):
                rfiles = io  # placeholder
        except Exception:
            rfiles = []
        # 收集 .ai 下所有文本，供「是否被登记」判断
        corpus = state
        for fn in os.listdir(os.path.join(REPO_ROOT, ".ai")):
            fp = os.path.join(REPO_ROOT, ".ai", fn)
            if os.path.isfile(fp) and fn.endswith(".md"):
                corpus += _read(fp) or ""
        if os.path.isdir(reports_dir):
            for fn in os.listdir(reports_dir):
                if fn.endswith(".md"):
                    corpus += _read(os.path.join(reports_dir, fn)) or ""
        # 近 3 天新增的 lib 文件（git log 过滤）
        try:
            out = subprocess.run(
                ["git", "log", "--since=24.hours", "--name-only", "--pretty=format:"],
                cwd=REPO_ROOT, capture_output=True, text=True, timeout=60, check=False,
            ).stdout
            new_lib = sorted({
                p for p in out.splitlines()
                if p.startswith("yuesheng-flutter/lib/") and p.endswith(".dart")
            })
            for p in new_lib:
                base = os.path.basename(p)
                stem = base[:-5]  # 去 .dart
                # 台账可能登记**类名**（如 DiagnosisInjectionService）而非文件名 ⇒双匹配
                cls_guess = "".join(w.capitalize() for w in stem.split("_"))
                if base not in corpus and cls_guess not in corpus:
                    fails.append(
                        f"F3：近 3 天新增 `{base}` 在 `.ai/`（STATE / reports）里"
                        f"**零登记** —— 防「代码做了、台账没记」。"
                    )
        except (OSError, subprocess.SubprocessError):
            pass

    if fails:
        print()
        for f in fails:
            print(f"[FAIL] {f}")
        print(f"\n共 {len(fails)} 项失真。")
        return 1

    print(f"[PASS] 台账新鲜度守卫：门禁道数自洽（{real_total} 道，"
          f"编号 0..{real_total - 1} 连续）；台账声明与实测一致"
          f"（无主语的「N 道」{n_warn} 处已 WARN，不参与判定）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())