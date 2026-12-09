# -*- coding: utf-8 -*-
"""R-019 函数行数扫描（只测不拆）。

背景
----
R-019 规定**函数 ≤ 50 行**（硬上限，比文件 300 行更重要）。

【历史口径】本脚本诞生时，项目门禁尚为**四道**（format / analyze / test /
circular），**没有一道检查 R-019** —— 这是 R-019 长期处于「已登记债务」状态却
无人门禁的原因之一。本脚本正是为补上这个测量能力而写。

【现状】口径归一后项目门禁已是**六道**（format / analyze / test / circular /
secrets / **本脚本 R-019**），**本脚本自身即门禁 5**，由 `scripts/gate.sh` 以
`--baseline tool/r019_baseline.json` 调用。因此上文「四道门禁无一检查 R-019」
的问题**已闭合**，此处保留仅为记录沿革。

【2026-10-30 扩展（T-20261030-04）】本脚本同时承担**文件级 ≤ 300 行**检查：
R-019 正文声明的「文件 ≤ 300 行」此前**无机器执行点**（`.ai/rules/README.md §四`
登记缺口：check_r019 只统计函数行数，看守面 5/97）。同一次扫描内输出
**fileViolations**（基线 key = 文件路径，存量豁免、只卡新增，与函数级同哲学），
**不新增门禁道**——仍由门禁 5（同一条 `--baseline` 调用）一并执行。

注意：本脚本**不做任何拆分**。仓库历史上曾有 `tool/r019_split.py`（part 分片
+ 逐字节保真），但该做法已被 X-025-ARCH 定性为**伪拆分**并回退 13 个 commit，
其 .py 已删（仅剩 __pycache__ 产物）。AGENTS.md 现明令：
  真分解 = 独立类 / 显式接口 / 依赖注入 / 职责级重构。

实现要点
--------
括号配平必须**字符串/注释感知**：Dart 函数体里常见
`{'a': 1}`、`'${x}'`、`// }` 等，裸配平会把这些当成块边界。
做法：先把源码逐字符扫描，生成等长「掩码」——字符串与注释区间内的字符
替换为空格（保留换行以维持行号），再在掩码上做配平与签名匹配。

用法
----
    python tool/check_r019.py                 # 扫 lib/，阈值 50
    python tool/check_r019.py --limit 60      # 自定义阈值
    python tool/check_r019.py --dir lib/services
    python tool/check_r019.py --top 30        # 只显示最严重的 N 个
    python tool/check_r019.py --json out.json # 落盘（给台账/ADR 用）
    # 债务止血模式：存量豁免，只卡新增（推荐接门禁的方式）
    python tool/check_r019.py --baseline tool/r019_baseline.json

退出码：无超限 → 0；有超限 → 1（可接入 gate.sh）。
        止血模式（--baseline）下**只卡新增**：仅当存在基线外新增项时返回 1，
        存量豁免项不影响退出码。

⚠️ `--json` 落盘一律**全量**（R-019 V4.14 的教训，对齐 check_circular.py）：
   基线过滤只影响**终端展示与退出码**，绝不影响落盘内容。否则
   `--baseline X --json X` 重生成基线时会写入过滤后结果，等于把全部存量
   债务一笔勾销——这是「基线自己把自己清空」型假绿。

基线文件 `tool/r019_baseline.json` 已入库——注意 `outputs/` 被 .gitignore
（.gitignore:75），基线不能放那里，否则门禁在别人机器上取不到。
"""
import argparse
import collections
import io
import json
import os
import re
import sys

DEFAULT_LIMIT = 50

# 文件级行数硬门槛（2026-12-09 舰长批「R-019 口径调整」§一-1）：
#   新建 .dart 文件 ≤ NEW_FILE_LIMIT 行；超出必须做职责级真分解，
#   或在卡面写明「为什么不能再拆」的理由（理由由主理人验收）。
#   历史：300 行（2026-10-30 T-20261030-04 起）。
NEW_FILE_LIMIT = 500

# 文件级行数棘轮容差：2026-12-09 舰长批「存量容差分级」，替换原
# `FILE_LINE_TOLERANCE = 0`（原取 0 的三条理由见 git 历史；本批以分级替代）：
#   · 基线内**存量豁免**文件 > LEGACY_FAT_FILE 行 ⇒ 本批容差 +1%，封顶 30 行；
#   · 基线内**存量豁免**文件 ≤ LEGACY_FAT_FILE 行 ⇒ 本批容差 +10 行；
#   · 新文件（不在基线）⇒ 容差恒 0，> NEW_FILE_LIMIT 即红；
#   · 超容差仍红；重钉基线必须附「这批为什么真需要长」并做负向验证（禁无声重钉）。
LEGACY_FAT_FILE = 500      # 存量分级线（与 NEW_FILE_LIMIT 同值；语义独立：一个是门槛，一个是分层）
LEGACY_TOL_PCT = 0.01      # >500 行档：+1%/批（向下取整）
LEGACY_TOL_CAP = 30        # >500 行档封顶 30 行
SMALL_TOL_LINES = 10       # ≤500 行档：+10 行

# 结构判据：单文件顶层类/函数数上限（2026-12-09 舰长批 §一-4②）。
# 取值 40 的依据：全库实测最大值 48（lib/services/chat_context_builder.dart），
# 40 是「当前能变红（负向探针 41 条必红）、又不把类型声明型文件
# （teaching_types 39 / tables 32）一并打成违规」的最大整数。
TOP_LEVEL_LIMIT = 40


def legacy_tolerance(base_lines):
    """存量豁免文件本批可增长的行数（2026-12-09 舰长批，分级刻度）。"""
    if base_lines > LEGACY_FAT_FILE:
        return min(LEGACY_TOL_CAP, int(base_lines * LEGACY_TOL_PCT))
    return SMALL_TOL_LINES

# 控制流关键字：出现在 `(` 之前的标识符若命中，说明这不是函数签名
CONTROL_KEYWORDS = {
    'if', 'else', 'for', 'while', 'switch', 'try', 'catch', 'finally',
    'do', 'return', 'await', 'assert', 'yield', 'when',
}

# 函数签名（在掩码行上匹配）
#
# 性能陷阱（本脚本首版踩到，扫 507 个文件跑了 15 分钟仍未结束）：
# 掩码把字符串/注释内容替换成**空格**后，原本很长的字符串字面量行会变成
# 超长空白行；若 ret 段写成 `[\w<>?,\s\[\]]+?`，`\s` 会在这些空白上反复
# 回溯 → 灾难性回溯。
# 三重防护：① ret 段限长 {1,60}?；② 调用方跳过超长行；③ 行内必须有 `(`。
#
# ★ 2026-10-29（`T-20261029-01`）ret 段补 `()` `{}`：
#   Dart **记录类型**返回 `({String a, bool b})` / `(int, String)` 里的括号
#   不在原字符类里 ⇒ 匹配失败 ⇒ 该函数**整条从统计中消失**（不是少算行数，
#   是「不存在」）。实证：`T-20261027-06` 收尾时把 `_streamLlm` 的签名从记录
#   类型改成 `Future<StreamOutcome>`，它才**第一次**被门禁 5 看见（140 行）。
#   全库复扫 ⇒ 另有 4 个函数从未被计入（`_buildSyndromeSections` 等）。
#   ⇒ 任何「把签名改成记录类型」的改动都能无意绕过 R-019，是逃逸口而非漏算。
#   负向验证：`scripts/_selftest_check_r019.py` 的 A1 探针（记录签名 60 行必报）。
SIG_RE = re.compile(
    r'^(?P<indent>[ \t]*)'
    r'(?:(?:static|external|abstract|final|const|late)\s+)*'
    r'(?P<ret>[\w<>?,\s\[\](){}]{1,60}?)\s+'
    r'(?P<name>[A-Za-z_$][\w$]*)'
    r'(?P<generics><[^>]*>)?\s*'
    r'\('
)

# 掩码行超过此长度直接跳过：函数签名不可能这么长，
# 超长的几乎都是被掩码掏空的长字符串行（灾难性回溯的温床）
MAX_SIG_LINE = 300


def build_mask(src):
    """生成等长掩码：字符串与注释区间置为空格（**保留换行以维持行号**）。

    ★ 2026-10-04 修（原实现在此处有塌行缺陷）：
    旧实现把掩码整体初始化为`' '`（含换行位置），而下方各分支只在
    `src[i] != '\n'` 时填空格、**从不把换行写回掩码** ⇒ 三引号字符串 /
    块注释里的换行被永久抹成空格，多行字符串把 N 行塌成 1 行，
    其后所有行号系统性前移。
    实测：progressive_diagnosis.dart 源 751 行 → 旧掩码 395 行（吃掉 356 行 = 47%），
    致buildMergePrompt 物理 67 行（真违规）被报成 34 行。
    本项目的 KB / prompt / skill 文件几乎全是多行字符串 ⇒ 该缺陷使 R-019
    对这批文件的「绿」失去鉴别力。
    修法：初始化时**按源位置保留换行**，其余仍为空格（等长掩码语义不变）。
    """
    n = len(src)
    # 换行位置必须保留，否则行号会因多行字符串/块注释而前移（见上方说明）
    mask = ['\n' if ch == '\n' else ' ' for ch in src]
    i = 0
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ''

        # 行注释
        if c == '/' and nxt == '/':
            while i < n and src[i] != '\n':
                i += 1
            continue
        # 块注释（可嵌套）
        if c == '/' and nxt == '*':
            depth = 1
            i += 2
            while i < n and depth > 0:
                if src[i] == '/' and i + 1 < n and src[i + 1] == '*':
                    depth += 1
                    i += 2
                elif src[i] == '*' and i + 1 < n and src[i + 1] == '/':
                    depth -= 1
                    i += 2
                else:
                    if src[i] != '\n':
                        mask[i] = ' '
                    i += 1
            continue
        # 三引号字符串
        triple = None
        for q in ("'''", '"""'):
            if src.startswith(q, i):
                triple = q
                break
        if triple:
            i += 3
            while i < n and not src.startswith(triple, i):
                if src[i] == '\\':
                    i += 2
                    continue
                if src[i] != '\n':
                    mask[i] = ' '
                i += 1
            i += 3
            continue
        # 单引号 / 双引号字符串（含 Dart raw 前缀 r'...'）
        if c in ('"', "'") or (c == 'r' and nxt in ('"', "'")):
            if c == 'r':
                i += 1
                c = src[i]
            i += 1
            while i < n and src[i] != c:
                if src[i] == '\\':
                    i += 2
                    continue
                if src[i] != '\n':
                    mask[i] = ' '
                i += 1
            i += 1
            continue

        mask[i] = c
        i += 1
    return ''.join(mask)


def match_block(mask, open_idx, o='{', c='}'):
    """从掩码上的开括号位置配平到对应的闭括号，返回闭括号下标；不配对返回 -1。"""
    depth = 0
    i = open_idx
    n = len(mask)
    while i < n:
        if mask[i] == o:
            depth += 1
        elif mask[i] == c:
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


# 参数列表配平后允许出现的修饰符（其后必须跟 `{`）
BODY_PREFIX_RE = re.compile(r'^(?:async|sync\*|sync)\s*\{')


def scan_file(path, limit):
    """返回该文件内超过 limit 行的函数清单。"""
    with io.open(path, encoding='utf-8', errors='replace') as f:
        src = f.read()
    mask = build_mask(src)
    lines = mask.split('\n')

    # 行首偏移表，便于 下标 -> (行号, 列号)
    offsets = []
    pos = 0
    for ln in lines:
        offsets.append(pos)
        pos += len(ln) + 1

    def line_of(idx):
        lo, hi = 0, len(offsets) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if offsets[mid] <= idx:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1  # 1-based

    results = []
    for ln_no, line in enumerate(lines, start=1):
        # 预筛（顺序即成本，从最便宜的开始）
        if '(' not in line:
            continue
        if len(line) > MAX_SIG_LINE:
            continue
        if '=>' in line:
            continue
        m = SIG_RE.match(line)
        if not m:
            continue
        name = m.group('name')
        if name in CONTROL_KEYWORDS:
            continue
        # 误报过滤（首版实测踩到）：
        #   `required void Function(String) markStage,` —— 函数**类型参数**被
        #   当成签名（name 落到 `Function` 上）。两条判据：
        #   ① 函数名叫 Function；② 行以 `,` 结尾（签名行不会以逗号收尾）
        if name == 'Function':
            continue
        if line.rstrip().endswith(','):
            continue
        # `(` 之后必须能找到 `{`（签名行或之后几行），且不能以 `;` 或 `=>` 收尾
        # ★ 2026-10-29：ret 段现在可能自带括号（记录类型 `({..})`）⇒
        #   `line.index('(', m.start())` 会命中**返回类型里**那个 `(`，
        #   随后配平到记录类型自己的 `)`，`after` 自然不是 `{` ⇒ 整条静默丢弃。
        #   正则末尾的 `\(` 就是参数列表起点 ⇒ 直接用 `m.end() - 1`。
        open_paren = m.end() - 1
        tail = line[open_paren:]
        if '=>' in tail or tail.rstrip().endswith(';'):
            continue

        # 区分「函数定义」与「函数调用」（最关键的一条判据）:
        #   定义 —— `Future<void> foo(...) async {`，参数列表配平后紧跟 `{`
        #   调用 —— `await customStatement('...');`，配平后紧跟 `;`
        # 首版缺这条，把 onCreate 回调里的 `await customStatement(` 当成定义，
        # 报出「402 行」的假冠军。
        close_paren = match_block(
            mask, offsets[ln_no - 1] + open_paren, o='(', c=')')
        if close_paren == -1:
            continue
        after = mask[close_paren + 1: close_paren + 80].lstrip()
        if after.startswith('{'):
            brace_idx = close_paren + 1 + (
                len(mask[close_paren + 1: close_paren + 80])
                - len(mask[close_paren + 1: close_paren + 80].lstrip()))
        elif BODY_PREFIX_RE.match(after):
            brace_idx = mask.index('{', close_paren)
        else:
            continue  # 不是定义（调用 / 声明 / 类型参数等）
        end_idx = match_block(mask, brace_idx, o='{', c='}')
        if end_idx == -1:
            continue
        end_line = line_of(end_idx)
        n_lines = end_line - ln_no + 1
        if n_lines > limit:
            results.append({
                'file': path.replace('\\', '/'),
                'func': name,
                'start': ln_no,
                'end': end_line,
                'lines': n_lines,
            })
    return results


# ── 函数级：纯装配类豁免名单（2026-12-09 舰长批「R-019 口径调整」§一-3）──
# 准入标准（三条同时满足，缺一不可）：
#   ① 函数体只有「字段逐项赋值 / 空值沿用 / 单目算术映射」三类语句；
#   ② 无分支结构（除 `??`、`?.`、三元这类空安全装配外不得有 if/switch/try）；
#   ③ 无 I/O、无 await、无回调调用（不触发副作用）。
# 名单按 (文件, 函数名) 精确匹配，不做通配——新增条目必须先改本表并走报批。
ASSEMBLY_EXEMPT = {
    # 95 行：copyWith 全字段装配（30+ 字段逐一 `field ?? this.field`）
    ('lib/config/app_palette.dart', 'copyWith'),
    # 60 行：lerp 逐通道线性插值（纯算术映射，无分支）
    ('lib/config/app_palette.dart', 'lerp'),
    # 56 行：copyWith 全字段装配
    ('lib/providers/writing_providers.dart', 'copyWith'),
}

# ── 结构判据（2026-12-09 舰长批 §一-4）──
# ① 禁 part 伪拆分（X-025-ARCH 定性）：判据是**冻结**而非零容忍——
#    仓库存量 55 条 `part '...';` + 54 个 `part of` 文件（多为知识库正文载体），
#    全部登记进基线；**新增即红**。
# ② 单文件顶层类/函数数上限 TOP_LEVEL_LIMIT：新文件超出即红，存量超出登记基线。
CLASS_RE = re.compile(
    r'^(?:abstract\s+|base\s+|final\s+|sealed\s+|interface\s+)*'
    r'(?:class|mixin|enum|extension|typedef)\b')
PART_OF_RE = re.compile(r'^\s*part\s+of\s')
PART_DIR_RE = re.compile(r"^\s*part\s+'")


def scan_structure(path):
    """返回 (part 指令条数, 顶层声明数) —— 结构判据用。

    · part：在**原文**上数（掩码把字符串掏空后 `part 'x.dart';` 就认不出了）；
    · 顶层声明：在**掩码**上数（避免把字符串/注释里的 class 字样算进来）。
    """
    try:
        src = io.open(path, encoding='utf-8', errors='replace').read()
    except OSError:
        return 0, 0
    parts = 0
    for ln in src.splitlines():
        if PART_OF_RE.match(ln) or PART_DIR_RE.match(ln):
            parts += 1
    mask = build_mask(src)
    top = 0
    for ln in mask.splitlines():
        s = ln.strip()
        if not s or ln.lstrip() != ln:
            continue
        if CLASS_RE.match(s):
            top += 1
            continue
        m = SIG_RE.match(ln)
        if m and m.group('name') not in CONTROL_KEYWORDS:
            top += 1
    return parts, top


def main():
    ap = argparse.ArgumentParser(description='R-019 函数行数扫描（只测不拆）')
    ap.add_argument('--dir', default='lib', help='扫描目录（默认 lib）')
    ap.add_argument('--limit', type=int, default=DEFAULT_LIMIT, help='行数阈值（默认 50）')
    ap.add_argument('--top', type=int, default=0, help='只显示最严重的 N 个（0=全部）')
    ap.add_argument('--json', default='', help='结果落盘 JSON 路径')
    ap.add_argument(
        '--baseline', default='',
        help='基线 JSON；给出后**只报基线之外的新增项**（债务止血模式：'
             '不追溯存量，只阻止继续恶化）。key 取 `file:func`，'
             '不取行号，避免无关改动导致行号漂移而误报。')
    ap.add_argument(
        '--include-generated', action='store_true',
        help='把生成文件（*.g.dart / *.freezed.dart）也计入。默认**排除**——'
             '它们由 build_runner 产出，改了会被重新生成覆盖，'
             'R-019 约束的是人工代码，计入只会让债务数字虚高且永不可清偿。')
    ap.add_argument(
        '--file-limit', type=int, default=NEW_FILE_LIMIT,
        help='文件级行数阈值（默认 %d；2026-10-30 T-20261030-04 起，'
             '与函数级同一扫描同一门禁 5 调用，key=文件路径。'
             '2026-12-09 舰长批：新文件 300→%d 行，>%d 才必须拆，'
             '或写明「为什么不能再拆」）'
             % (NEW_FILE_LIMIT, NEW_FILE_LIMIT, NEW_FILE_LIMIT))
    args = ap.parse_args()

    # fail-closed 防护：`--baseline X --json X` 同传 = 拿过滤后/当前结果覆盖基线，
    # 是「基线自己把自己清空」型假绿的入口。重钉基线必须只走显式 UPDATE 入口：
    #   python tool/check_r019.py --json tool/r019_baseline.json   （不带 --baseline）
    if args.baseline and args.json:
        # 注意：此刻 --json 目标可能尚未生成，不能用 os.path.samefile（对不存在
        # 路径会抛 FileNotFoundError）；按归一化路径字符串比较即可。
        if os.path.normcase(os.path.abspath(args.baseline)) == \
           os.path.normcase(os.path.abspath(args.json)):
            print('REFUSED: --baseline 与 --json 指向同一文件（同传会覆盖基线）。'
                  '重钉基线请去掉 --baseline，只走 --json 显式 UPDATE 入口。',
                  file=sys.stderr)
            return 2

    # 生成文件后缀：Drift / Freezed / json_serializable 的产物。
    # 本仓实测 lib/data/database/database.g.dart 一个文件就贡献 27 条超限，
    # 占基线 262 条的 10%，且**永远无法通过重构消除**——不排除它，
    # 「清偿完毕后去掉 --baseline 转全量卡口」这个目标就永远无法达成。
    GEN_SUFFIXES = ('.g.dart', '.freezed.dart')

    all_hits = []
    all_file_hits = []   # 文件级（2026-10-30 T-20261030-04）：超 --file-limit 的文件
    all_part_hits = []   # 结构判据①：含 part / part of 的文件（2026-12-09）
    all_top_hits = []    # 结构判据②：顶层声明超 TOP_LEVEL_LIMIT 的文件
    long_files = []      # 2026-12-09 批：>1200 行的人工文件清单（生成物已排除）
    file_count = 0
    gen_skipped = 0
    gen_excluded_files = []
    for root, dirs, files in os.walk(args.dir):
        dirs[:] = [d for d in dirs if d not in ('.git', 'build', '.dart_tool')]
        for fn in files:
            if not fn.endswith('.dart'):
                continue
            if not args.include_generated and fn.endswith(GEN_SUFFIXES):
                gen_skipped += 1
                gen_excluded_files.append(os.path.join(root, fn).replace('\\', '/'))
                continue
            file_count += 1
            if file_count % 100 == 0:
                # 进度输出：首版跑了 15 分钟无任何输出，看起来像挂死
                print('  ...已扫 %d 个文件，累计命中 %d（文件级 %d）'
                      % (file_count, len(all_hits), len(all_file_hits)), flush=True)
            fpath = os.path.join(root, fn)
            all_hits.extend(scan_file(fpath, args.limit))
            # 文件级物理行数（splitlines：不含末尾空串，与编辑器显示一致）
            try:
                with io.open(fpath, encoding='utf-8', errors='replace') as f:
                    n_lines = len(f.read().splitlines())
            except OSError:
                n_lines = 0
            if n_lines > 1200:
                long_files.append({
                    'file': fpath.replace('\\', '/'),
                    'lines': n_lines,
                })
            if n_lines > args.file_limit:
                all_file_hits.append({
                    'file': fpath.replace('\\', '/'),
                    'lines': n_lines,
                })
            # 结构判据（2026-12-09 舰长批 §一-4）
            part_n, top_n = scan_structure(fpath)
            if part_n:
                all_part_hits.append({
                    'file': fpath.replace('\\', '/'),
                    'parts': part_n,
                })
            if top_n > TOP_LEVEL_LIMIT:
                all_top_hits.append({
                    'file': fpath.replace('\\', '/'),
                    'top': top_n,
                })

    # 纯装配类豁免：从判据面移出，但**保留在落盘里**供审计（2026-12-09 §一-3）
    exempt_hits = [h for h in all_hits
                   if (h['file'], h['func']) in ASSEMBLY_EXEMPT]
    all_hits = [h for h in all_hits
                if (h['file'], h['func']) not in ASSEMBLY_EXEMPT]

    # 债务止血模式：只报基线之外的新增项
    #
    # key 取 `file:func`，**不取行号**（无关改动会让行号漂移而误报）。
    # 但同一文件里可能有同名函数（如一个 .dart 内多个 Widget 的 build），
    # 所以按**计数**比较而非集合去重——首版用集合去重，264 条被并成 216 个 key，
    # 48 个同名函数互相顶掉，新增的同名函数会被误判为「存量」而漏报。
    #
    # ⚠️ 落盘/报告分离（R-019 V4.14 的教训，对齐 check_circular.py:165-172）：
    #    `all_hits` 始终保存**全量**结果；基线过滤只产出 `report_hits` 供终端展示。
    #    旧写法是 `all_hits = kept`（就地覆盖），于是 `--baseline X --json X`
    #    重生成基线时写入的是**过滤后**结果——等于把全部存量债务一笔勾销。
    #    这正是「假绿」的一种：基线自己把自己清空了。
    report_hits = all_hits
    baseline_total = 0
    baseline_errors = []   # 基线条目损坏（fail-closed，见文件级过滤处）
    if args.baseline:
        with io.open(args.baseline, encoding='utf-8') as f:
            base = json.load(f)
        base_counter = collections.Counter(
            '%s:%s' % (v['file'], v['func']) for v in base['violations'])
        baseline_total = sum(base_counter.values())

        cur_counter = collections.Counter(
            '%s:%s' % (h['file'], h['func']) for h in all_hits)
        # 每个 key 取「超出的条数」里最长的几条作为新增
        extra_needed = {
            k: max(0, cur_counter[k] - base_counter.get(k, 0))
            for k in cur_counter
        }
        kept = []
        by_key = {}
        for h in all_hits:
            by_key.setdefault('%s:%s' % (h['file'], h['func']), []).append(h)
        for k, need in extra_needed.items():
            if need <= 0:
                continue
            kept.extend(
                sorted(by_key[k], key=lambda r: -r['lines'])[:need])
        report_hits = kept

        # 文件级基线过滤（2026-10-30 T-20261030-04；T-20261030-08 加行数棘轮；
        # 2026-12-09 换成分级容差 legacy_tolerance）：
        # key = 文件路径（身份）+ 登记时的行数（量）。
        #   · 身份：基线里没有的文件一旦超线 ⇒ 新增（新文件容差恒 0）；
        #   · 量：基线里有的文件，当前 > 登记值 + legacy_tolerance(登记值) ⇒ 变胖；
        #   · 变瘦不报 —— 只卡变胖不卡变瘦，避免正当拆分收益被反向误伤。
        # fail-closed：基线条目读不到整数 lines ⇒ 判红，绝不把「读不到数」当「无违规」。
        base_file_lines = {}
        bad_files = set()
        for v in base.get('fileViolations', []):
            n = v.get('lines')
            if isinstance(n, bool) or not isinstance(n, int) or n < 0:
                bad_files.add(v.get('file'))
                baseline_errors.append(
                    '%s：fileViolations 缺可读 lines（实测 %r）'
                    % (v.get('file'), n))
                continue
            base_file_lines[v['file']] = n
        report_file_hits = []
        for h in all_file_hits:
            if h['file'] in bad_files:
                continue
            base_n = base_file_lines.get(h['file'])
            if base_n is None:
                # 新文件：容差恒 0（500 行门槛硬卡，501 必红）
                report_file_hits.append(
                    dict(h, base_lines=None, kind='new', tol=0))
            else:
                tol = legacy_tolerance(base_n)
                if h['lines'] > base_n + tol:
                    report_file_hits.append(
                        dict(h, base_lines=base_n, kind='grown', tol=tol))

        # 结构判据基线过滤（2026-12-09 §一-4）：冻结存量，新增即红。
        st = base.get('structural', {})
        base_part = st.get('partDirectives', {})
        base_top = {v['file']: v['top']
                    for v in st.get('topLevelViolations', [])}
        report_part_hits = []
        for h in all_part_hits:
            b = base_part.get(h['file'])
            if b is None:
                report_part_hits.append(dict(h, base_parts=None, kind='new'))
            elif h['parts'] > b:
                report_part_hits.append(dict(h, base_parts=b, kind='grown'))
        report_top_hits = []
        for h in all_top_hits:
            b = base_top.get(h['file'])
            if b is None:
                report_top_hits.append(dict(h, base_top=None, kind='new'))
            elif h['top'] > b:
                report_top_hits.append(dict(h, base_top=b, kind='grown'))

        # ── part 棘轮（2026-12-09 舰长批 §一-2）：只许减不许增 ──
        # 三态实算（不凭印象）：
        #   · increased：出现基线外的新 part 文件（含「把既有文件改写成 part：
        #     原文件消失 + 新 part 文件出现」——新 part 文件基线无登记，判增），
        #     或存量文件 part 指令条数变多 ⇒ 判红；
        #   · reduced：基线里的 part 文件本轮不再含 part（合法清偿，允许通过）；
        #   · equal：文件集合与条数都不变。
        cur_part_files = {h['file'] for h in all_part_hits}
        base_part_files = set(base_part)
        part_added = sorted(cur_part_files - base_part_files)
        part_grown = sorted(h['file'] for h in report_part_hits
                             if h['kind'] == 'grown')
        part_removed = sorted(base_part_files - cur_part_files)
        if part_added or part_grown:
            part_state = 'increased'
        elif part_removed:
            part_state = 'reduced'
        else:
            part_state = 'equal'
    else:
        report_file_hits = all_file_hits
        report_part_hits = all_part_hits
        report_top_hits = all_top_hits
        part_state = 'n/a'
        part_added = part_grown = part_removed = []

    # 终端展示用过滤后结果；`all_hits`（全量）仅用于落盘，绝不就地覆盖。
    report_hits = sorted(report_hits, key=lambda r: -r['lines'])
    shown = report_hits[:args.top] if args.top else report_hits

    # ★ 空分母守卫（2026-11-06 机制体检 N1）：目录不存在 / cwd 不对 / 全是生成文件时
    #   file_count=0，旧版仍打印「无新增超限 ✓」并 rc=0 ⇒ 典型 fail-open。
    #   分母为 0 时结论恒真，那叫「没测」不叫「通过」，必须显式报错并拒绝落基线。
    if file_count == 0:
        print('DENOM dart_files count=0 (dir=%s, cwd=%s)'
              % (args.dir, os.getcwd()))
        print('EMPTY-DENOMINATOR denom=dart_files count=0 —— '
              '扫描分母为 0 时禁止判绿（检查 --dir 与当前工作目录）',
              file=sys.stderr)
        return 2

    mode = ('止血模式（基线 %s，存量 %d 个豁免，只报新增）'
            % (args.baseline, baseline_total)) if args.baseline else '全量模式'
    print('=' * 68)
    print('R-019 函数行数扫描：目录=%s  阈值=%d 行  文件数=%d'
          % (args.dir, args.limit, file_count))
    if gen_skipped:
        print('已排除生成文件 %d 个（--include-generated 可计入）：%s'
              % (gen_skipped, '、'.join(sorted(gen_excluded_files))))
    print('模式：%s' % mode)
    print('=' * 68)
    if not report_hits:
        if args.baseline:
            print('无**新增**超限函数 ✓（全量 %d 个均已在基线内豁免）'
                  % len(all_hits))
        else:
            print('无超限函数 ✓')
    else:
        print('超 %d 行的函数：%d 个（按行数降序%s）'
              % (args.limit, len(report_hits),
                 '，显示前 %d' % args.top if args.top else ''))
        print('')
        print('%-8s %-6s %-40s %s' % ('行数', '起行', '函数', '文件'))
        print('-' * 68)
        for r in shown:
            print('%-8d %-6d %-40s %s:%d'
                  % (r['lines'], r['start'], r['func'][:40],
                     r['file'], r['start']))

        # 按文件聚合
        by_file = {}
        for r in report_hits:
            by_file.setdefault(r['file'], []).append(r)
        print('')
        print('按文件聚合（超限函数数 ≥ 2 的）：')
        for f, rs in sorted(by_file.items(), key=lambda kv: -len(kv[1])):
            if len(rs) < 2:
                continue
            print('  %-58s %d 个（最长 %d 行）'
                  % (f, len(rs), max(x['lines'] for x in rs)))

    # ── 文件级 ≤ --file-limit 行（2026-10-30 T-20261030-04）──
    print('')
    print('─' * 68)
    print('文件级 ≤ %d 行（R-019 文件声明；基线模式下卡新增文件 + 存量变胖，'
          '存量容差分级 >%d 行 +1%%/批封顶 %d 行、≤%d 行 +%d 行）'
          % (args.file_limit, LEGACY_FAT_FILE, LEGACY_TOL_CAP,
             LEGACY_FAT_FILE, SMALL_TOL_LINES))
    report_file_hits = sorted(report_file_hits, key=lambda r: -r['lines'])
    if not report_file_hits:
        print('无**新增/变胖**超 %d 行文件 ✓（全量 %d 个超线文件均未超基线登记值）'
              % (args.file_limit, len(all_file_hits))
              if args.baseline else '无超 %d 行文件 ✓' % args.file_limit)
    else:
        if args.baseline:
            print('★超 %d 行的**新增**文件：%d 个（存量 %d 个已在基线内）'
                  % (args.file_limit, len(report_file_hits), len(all_file_hits)))
        else:
            print('★超 %d 行的文件（全量模式）：%d 个'
                  % (args.file_limit, len(report_file_hits)))
        for r in report_file_hits:
            if r.get('kind') == 'grown':
                print('  %-6d 行  %s  （基线 %d → 现 %d，容差 %d）'
                      % (r['lines'], r['file'], r['base_lines'],
                         r['lines'], r['tol']))
            else:
                print('  %-6d 行  %s' % (r['lines'], r['file']))

    # ── 结构判据（2026-12-09 舰长批「R-019 口径调整」§一-4）──
    print('')
    print('─' * 68)
    print('结构判据：part 棘轮只许减不许增（X-025-ARCH）；'
          '单文件顶层声明 ≤ %d' % TOP_LEVEL_LIMIT)
    if args.baseline:
        print('part 棘轮状态：%s（新增 %d / 变多 %d / 清偿减少 %d）'
              % (part_state, len(part_added), len(part_grown), len(part_removed)))
    if not report_part_hits and not report_top_hits:
        print('结构判据 ✓（part 冻结未新增、顶层声明未超）'
              if args.baseline else '结构判据：全量模式无超限')
    else:
        for r in report_part_hits:
            if r.get('kind') == 'grown':
                print('  ★part 新增：%s（基线 %d → 现 %d 条 part 指令）'
                      % (r['file'], r['base_parts'], r['parts']))
            else:
                print('  ★出现 part 伪拆分：%s（%d 条）' % (r['file'], r['parts']))
        for r in report_top_hits:
            if r.get('kind') == 'grown':
                print('  ★顶层声明变多：%s（基线 %d → 现 %d > %d）'
                      % (r['file'], r['base_top'], r['top'], TOP_LEVEL_LIMIT))
            else:
                print('  ★顶层声明 %d > %d：%s'
                      % (r['top'], TOP_LEVEL_LIMIT, r['file']))

    if exempt_hits:
        print('')
        print('纯装配类豁免（不计判据，仅供审计）：%d 个函数'
              % len(exempt_hits))
        for h in exempt_hits:
            print('  %-5d 行  %s:%s' % (h['lines'], h['file'], h['func']))

    if baseline_errors:
        print('')
        print('★基线损坏（fail-closed）：%d 条 fileViolations 读不到可读的行数'
              % len(baseline_errors))
        for e in baseline_errors[:20]:
            print('  ' + e)
        if len(baseline_errors) > 20:
            print('  ...（其余 %d 条略）' % (len(baseline_errors) - 20))

    if args.json:
        # ⚠️ 落盘一律**全量**（R-019 V4.14 的教训）：report_hits 此时已被基线
        # 过滤过，若落它，`--baseline X --json X` 重生成基线就等于把存量债务
        # 一笔勾销。落 all_hits（未过滤的全量），并显式提示落的是全量。
        #
        # ⚠️ newline='\n' 必须显式指定（2026-09-12 实证）：Python 在 Windows
        #    文本模式下会把 '\n' 翻译成 '\r\n'。基线文件由本脚本生成，
        #    若不锁死换行符，**每次重生成都会把索引里的 LF 变成 CRLF**，
        #    造成工作区与索引长期不一致（V4.4：本项目要求 blob 为 LF）。
        #    实测：重生成后 `git ls-files --eol` 报 `i/lf w/crlf`。
        with io.open(args.json, 'w', encoding='utf-8', newline='\n') as f:
            f.write(json.dumps({
                'dir': args.dir, 'limit': args.limit,
                'fileLimit': args.file_limit,
                'fileCount': file_count, 'violations': all_hits,
                'fileViolations': all_file_hits,
                'structural': {
                    'topLevelLimit': TOP_LEVEL_LIMIT,
                    'partDirectives': {
                        h['file']: h['parts'] for h in all_part_hits},
                    'topLevelViolations': all_top_hits,
                    'partRatcheting': {
                        'state': part_state,
                        'baselineCount': len(base_part) if args.baseline else len(all_part_hits),
                        'currentCount': len(all_part_hits),
                        'added': part_added,
                        'grown': part_grown,
                        'removed': part_removed,
                    },
                },
                'assemblyExempt': exempt_hits,
                'generatedExcluded': {
                    'count': gen_skipped,
                    'files': sorted(gen_excluded_files),
                    'suffixes': list(GEN_SUFFIXES),
                },
                'longFilesOver1200': sorted(long_files, key=lambda r: -r['lines']),
                'scanFace': {
                    'dartTotalOnDisk': file_count + gen_skipped,
                    'generatedExcluded': gen_skipped,
                    'scannedNonGen': file_count,
                },
            }, ensure_ascii=False, indent=2))
        print('\n已落盘：%s' % args.json)
        print('  （--json 落的是全量结果 %d 条，非基线过滤后的 %d 条）'
              % (len(all_hits), len(report_hits)))
        print('  （文件级全量 %d 条 fileViolations 一并落盘）' % len(all_file_hits))
        print('  （结构判据：part 文件 %d 个、超顶层上限文件 %d 个）'
              % (len(all_part_hits), len(all_top_hits)))

    # 退出码语义（止血模式下只卡新增）：
    #   全量模式 → 有任何超限（函数 / 文件级 / 结构）即 1
    #   止血模式 → 存在**基线外新增**（函数 / 文件级 / 结构）或**基线条目损坏**时 1；
    #              存量豁免不影响退出码
    return 1 if (report_hits or report_file_hits or report_part_hits
                 or report_top_hits or baseline_errors) else 0


if __name__ == '__main__':
    sys.exit(main())
