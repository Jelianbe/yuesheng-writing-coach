#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""B · 不可逆声明闸 —— 「只写一次 / 写后不变」列的显式声明守卫（T-20261215-03 §2.2）。

背景
----
月笙缺陷产线的一类问题：单向状态机无逆操作。有些列是「只写一次、写后不变」
语义（`removed_at` 有移除无恢复、`beginner_level` 一次写库终身），代码定义处
却没有任何地方声明这件事 —— 后来人不知道改它要付什么代价。本闸要求这类列的
定义处**必须有显式声明**，三态必居其一：

    @reversible: <逆操作入口>      （有逆操作，写明入口）
    @irreversible: <不可逆理由>    （终态/只写一次，写明理由）
    @mutable                      （普通可变位，声明即可）

缺声明 ⇒ FAIL（WARN 级，本批不接门禁、不阻断收尾）。

判据
----
- **B1**：判定集合 = 人工名单（snake 名跨表全命中）∪ 正则兜底（`first_/initial_/
  original_` 前缀、`_hash/_fingerprint/_at/_on` 后缀）；兜底命中须先过记账豁免表。
- **B2**：marker 必须附着在列声明紧邻处（上方连续注释行，允许夹 1 个空行以内；
  或声明行同行尾注释），或登记在 `--contract` 契约文档里。**不接受同文件任意位置
  的 marker**（文件头一句注释不能把整表洗白）。
- **B3**：基线登记项须带 `reason` + `due`；缺件、reason 含 `TODO`、或登记项在
  当前 universe 已消失（基线腐烂）⇒ exit 2。
- **B4**：清单外对象检出 —— 兜底命中但未入人工名单的列（名单可扩点），以及
  `lib/data/database/` 下有列定义但未被扫描的文件（清单外候选）。默认不影响 rc，
  `--strict-discovery` 时 rc=1。

★ 已知局限（勿删，方法论实测教训）
------------------------------------
① **本闸只判声明有无，不判声明真伪**：marker 写的是可逆还是不可逆、理由成不成立，
   属人工评审面，机器不核（真伪是评审的事，本闸不替评审背书）。
② 人工名单 + 正则兜底必有漏网：语义不可逆但命名不带特征的列不会被捞到，名单只能
   靠评审与 discovery 臂逐步扩充。
③ `*_table.dart` 类文件（如 `diagnosis_retry_archive_table.dart`）当前不在扫描面，
   靠 discovery 臂报为清单外候选；drift 生成物 `*.g.dart` 不扫。
④ 表名默认按 drift 惯例由类名转 snake_case；`.named('xxx')` 显式改名已支持，
   若出现其他改名形态（如覆写 `$columns`）本闸取不到。

用法
----
    python tool/check_irreversible_fields.py                  # 默认根=脚本父目录
    python tool/check_irreversible_fields.py --root <路径>
    python tool/check_irreversible_fields.py --list          # 全量判定集合
    python tool/check_irreversible_fields.py --baseline tool/irr_baseline.json
    python tool/check_irreversible_fields.py --update-baseline tool/irr_baseline.json
    python tool/check_irreversible_fields.py --json          # 机器可读报告
    python tool/check_irreversible_fields.py --selftest      # 内置合成夹具自检
    python tool/check_irreversible_fields.py --contract tool/structure_declarations.contract.md

退出码
------
    0 = 通过（或止血模式下无新增违规）
    1 = 新增违规 / 哨兵异常（判据恒真、空 universe、空扫假绿）
    2 = 基线或完整性错误（基线缺件 / 腐烂 / 结构非法）

留痕：卡 `T-20261215-03` §2.2。纯标准库、不联网。
"""

from __future__ import annotations

import argparse
import contextlib
import io
import json
import os
import re
import shutil
import sys
import tempfile
from datetime import date, timedelta

# ──────────────────────────── 常量 ────────────────────────────

DB_DIR = os.path.join('lib', 'data', 'database')
# 扫描面：`tables_*.dart`（6 个域文件）；barrel `tables.dart` 只做 re-export，零列。
SCAN_PREFIX = 'tables_'
CONTRACT_DEFAULT = os.path.join('tool', 'structure_declarations.contract.md')

# 人工名单（snake 名，跨表全命中）—— 首版人工核实，留痕 T-20261215-03 §2.2。
MANUAL_COLUMNS = {
    'removed_at',        # 软移除：有移除无恢复，恢复须新建行（ADR-0021）
    'beginner_level',    # 一次写库终身：学员档位定档后不回退
    'confirmed_at',      # 确认时点：确认态写入后不撤销
    'diagnosis_summary', # 诊断结论摘要：落库后不改写
}

# 正则兜底：前缀 first_/initial_/original_，后缀 _hash/_fingerprint/_at/_on。
FALLBACK_RE = re.compile(
    r'^first_|^initial_|^original_|_hash$|_fingerprint$|_at$|_on$')

# 记账豁免表：纯审计 / 记账时间戳，不构成可逆性状态机，兜底不捞。
#   created_at / updated_at   —— 行创建与最后更新时点，随写随变，不表达业务终态；
#   last_diagnosed_at         —— 最近诊断时点，记账滚动字段；
#   next_review_at            —— 下次复习时点，排程字段，可重排。
EXEMPT_COLUMNS = {
    'created_at',
    'updated_at',
    'last_diagnosed_at',
    'next_review_at',
}

MARKER_RE = re.compile(r'@(reversible|irreversible|mutable)\b\s*:?')
CONTRACT_LINE_RE = re.compile(
    r'@(irreversible|reversible|mutable)\s+([A-Za-z0-9_.]+)\s*—\s*(.+)')

_CLASS_RE = re.compile(r'^class\s+(\w+)\s+extends\s+Table\b')
_TABLENAME_RE = re.compile(r"String\s+get\s+tableName\s*=>\s*'([^']+)'")
_GETTER_RE = re.compile(
    r'(Text|Int|Real|Bool|DateTime|BigInt)Column\s+get\s+(\w+)\s*=>')
_NAMED_RE = re.compile(r"\.named\(\s*'([^']+)'\s*\)")
_GETTER_TAIL_RE = re.compile(r'\)\s*\(\s*\)\s*;')

BASELINE_DAYS = 30


# ──────────────────────────── 工具 ────────────────────────────

def camel_to_snake(name: str) -> str:
    """驼峰转 snake_case（与 drift 默认列名转换同惯例）。"""
    s = re.sub(r'(?<=[a-z0-9])(?=[A-Z])', '_', name)
    return s.lower()


def _read_lines(path: str) -> list[str]:
    with open(path, encoding='utf-8', errors='replace') as fh:
        return fh.read().splitlines()


def attached_comment_pool(lines: list[str], idx: int) -> list[str]:
    """取声明首行往上的连续注释行（允许夹 1 个空行以内，遇第二个空行或代码停止）。"""
    pool: list[str] = []
    blank_seen = 0
    i = idx - 1
    while i >= 0:
        stripped = lines[i].strip()
        if stripped == '':
            blank_seen += 1
            if blank_seen > 1:
                break
            i -= 1
            continue
        if stripped.startswith('///') or stripped.startswith('//'):
            pool.append(lines[i])
            blank_seen = 0
            i -= 1
            continue
        break
    return pool


def find_marker(lines: list[str], idx: int, getter_line: str) -> str | None:
    """在紧邻注释块 + 同行尾注释里找 marker；找不到返回 None。"""
    pool = attached_comment_pool(lines, idx)
    if '//' in getter_line:
        pool.append(getter_line.split('//', 1)[1])
    for text in pool:
        m = MARKER_RE.search(text)
        if m:
            return m.group(1)
    return None


# ──────────────────────────── 解析 ────────────────────────────

def parse_schema_file(path: str, rel: str) -> list[dict]:
    """解析单个 schema 文件，返回列记录列表。

    每条：{key, table, column, dart, file, line, set, marker, verdict}
    """
    lines = _read_lines(path)
    columns: list[dict] = []
    cur_class: str | None = None
    cur_table: str | None = None

    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]
        cm = _CLASS_RE.match(line.strip())
        if cm:
            cur_class = cm.group(1)
            cur_table = camel_to_snake(cur_class)
            i += 1
            continue
        if cur_class is not None and line.strip() == '}':
            cur_class = None
            cur_table = None
            i += 1
            continue
        tm = _TABLENAME_RE.search(line)
        if tm and cur_class is not None:
            cur_table = tm.group(1)
        gm = _GETTER_RE.search(line)
        if gm and cur_class is not None and cur_table is not None:
            dart = gm.group(2)
            decl = line
            # 跨行 getter：续读到声明收尾 `)();`，仅用于取 .named() 显式改名。
            j = i
            while not _GETTER_TAIL_RE.search(lines[j]) and j + 1 < n:
                j += 1
                decl += '\n' + lines[j]
            nm = _NAMED_RE.search(decl)
            snake = nm.group(1) if nm else camel_to_snake(dart)
            marker = find_marker(lines, i, line)
            columns.append({
                'key': '%s.%s' % (cur_table, snake),
                'table': cur_table,
                'column': snake,
                'dart': dart,
                'file': rel,
                'line': i + 1,
                'set': None,
                'marker': marker,
                'verdict': 'declared' if marker else 'missing_declaration',
            })
        i += 1
    return columns


def discover_candidates(root: str, scanned: set[str]) -> list[dict]:
    """database 目录下有列定义但未被扫描的文件（清单外候选）。"""
    out: list[dict] = []
    db = os.path.join(root, DB_DIR)
    if not os.path.isdir(db):
        return out
    for name in sorted(os.listdir(db)):
        if not name.endswith('.dart') or name.endswith('.g.dart'):
            continue
        if name in scanned:
            continue
        p = os.path.join(db, name)
        if not os.path.isfile(p):
            continue
        try:
            txt = ''.join(_read_lines(p))
        except OSError:
            continue
        hits = len(_GETTER_RE.findall(txt))
        if hits:
            out.append({'file': name, 'columns': hits})
    return out


def load_contract(path: str) -> dict[str, str]:
    """契约文档：`@irreversible <表>.<列> — <理由>` 形态；文件缺失视为无来源。"""
    out: dict[str, str] = {}
    if not os.path.exists(path):
        return out
    for line in _read_lines(path):
        m = CONTRACT_LINE_RE.search(line)
        if m:
            out[m.group(2)] = m.group(1)
    return out


# ──────────────────────────── 判定 ────────────────────────────

def evaluate(root: str, contract_path: str | None = None,
             baseline_path: str | None = None,
             strict_discovery: bool = False) -> tuple[int, dict]:
    """跑判定，返回 (rc, report)。"""
    db = os.path.join(root, DB_DIR)
    report: dict = {
        'root': root,
        'scanned_files': [],
        'columns': [],
        'discovery': {'fallback_only': [], 'candidate_files': [],
                      'scanned_count': 0, 'candidate_count': 0},
        'baseline': {'entries': {}, 'errors': []},
    }

    if not os.path.isdir(db):
        # universe 为空：不许空扫假绿。
        report['baseline']['errors'].append('schema 目录不存在：%s' % DB_DIR)
        return 1, report

    scanned: set[str] = set()
    all_columns: list[dict] = []
    for name in sorted(os.listdir(db)):
        if not name.endswith('.dart') or name.endswith('.g.dart'):
            continue
        if not name.startswith(SCAN_PREFIX):
            continue
        p = os.path.join(db, name)
        if not os.path.isfile(p):
            continue
        cols = parse_schema_file(p, os.path.join(DB_DIR, name).replace(os.sep, '/'))
        if len(cols) == 0:
            # 扫描面文件解析出 0 列 ⇒ 结构变化或解析失效，不许假绿。
            report['baseline']['errors'].append(
                '扫描文件 %s 解析出 0 列 —— schema 结构变化，先人工核实' % name)
            return 1, report
        scanned.add(name)
        all_columns.extend(cols)

    report['scanned_files'] = sorted(scanned)
    report['discovery']['scanned_count'] = len(scanned)

    contract = load_contract(contract_path) if contract_path else {}

    judged: list[dict] = []
    for col in all_columns:
        snake = col['column']
        if snake in MANUAL_COLUMNS:
            col['set'] = 'manual'
        elif FALLBACK_RE.search(snake) and snake not in EXEMPT_COLUMNS:
            col['set'] = 'fallback'
        else:
            continue  # 不在判定集合
        # 契约文档登记视同附着声明。
        if col['key'] in contract:
            col['marker'] = contract[col['key']]
            col['verdict'] = 'declared'
        judged.append(col)

    # 基线装载与校验。
    baseline_entries: dict[str, dict] = {}
    if baseline_path and os.path.exists(baseline_path):
        try:
            with open(baseline_path, encoding='utf-8') as fh:
                data = json.load(fh)
            node = (data.get('checks', {})
                    .get('irreversible_fields', {})
                    .get('columns', {}))
            if not isinstance(node, dict):
                report['baseline']['errors'].append('基线结构非法：checks.irreversible_fields.columns 非对象')
                return 2, report
            baseline_entries = node
        except (OSError, json.JSONDecodeError) as exc:
            report['baseline']['errors'].append('基线读取失败：%s' % exc)
            return 2, report

    universe_keys = {c['key'] for c in judged}
    # B3：基线缺件 / TODO / 腐烂。
    for key, meta in baseline_entries.items():
        reason = (meta or {}).get('reason')
        due = (meta or {}).get('due')
        if not reason or not due:
            report['baseline']['errors'].append(
                '基线登记 %s 缺 reason/due（登记项必带精核依据与到期日）' % key)
        elif 'TODO' in str(reason):
            report['baseline']['errors'].append(
                '基线登记 %s 的 reason 仍含 TODO —— 未精核，不得登记' % key)
        if key not in universe_keys:
            report['baseline']['errors'].append(
                '基线登记 %s 在当前 universe 已不存在 —— 基线腐烂，须重生成' % key)

    if report['baseline']['errors']:
        return 2, report

    # 判定落盘：基线登记 ⇒ registered；其余缺声明 ⇒ missing_declaration。
    for col in judged:
        if col['key'] in baseline_entries:
            col['verdict'] = 'registered'
            col['reason'] = baseline_entries[col['key']].get('reason', '')
            col['due'] = baseline_entries[col['key']].get('due', '')
        report['columns'].append(col)

    missing = [c for c in judged if c['verdict'] == 'missing_declaration']
    report['discovery']['fallback_only'] = [
        c['key'] for c in judged if c['set'] == 'fallback']

    candidates = discover_candidates(root, scanned)
    report['discovery']['candidate_files'] = candidates
    report['discovery']['candidate_count'] = len(candidates)

    rc = 0
    if missing:
        rc = 1
    if strict_discovery and candidates:
        rc = 1
    report['rc'] = rc
    return rc, report


# ──────────────────────────── 哨兵（C8） ────────────────────────────

def _sentinel_fixture(root: str, evaluate_fn=evaluate) -> dict:
    """内置合成夹具：一个无声明的列，正确答案必须 FAIL。

    `evaluate_fn` 可注入（默认模块级 `evaluate`），便于哨兵臂做恒真探针验证。
    """
    db = os.path.join(root, DB_DIR)
    os.makedirs(db, exist_ok=True)
    with open(os.path.join(db, 'tables_sentinel.dart'), 'w', encoding='utf-8') as fh:
        fh.write(
            'class SentinelTable extends Table {\n'
            '  IntColumn get removedAt => integer().nullable()();\n'
            '}\n')
    _, report = evaluate_fn(root)
    return report


def sentinel_check(root: str, evaluate_fn=evaluate) -> int:
    """夹具本应 FAIL；若报 PASS ⇒ 判据恒真（探针恒真），哨兵异常 exit 1。"""
    report = _sentinel_fixture(root, evaluate_fn)
    cols = report.get('columns', [])
    if cols and cols[0]['verdict'] == 'declared':
        print('FAIL 哨兵异常：判据恒真，脚本空转（夹具本应 FAIL 却报 PASS）')
        return 1
    if not cols:
        print('FAIL 哨兵异常：夹具未产出判定列（空 universe）')
        return 1
    return 0


# ──────────────────────────── 自检 ────────────────────────────

def _make_root(tmp: str, tag: str, body: str, baseline: dict | None = None) -> str:
    root = os.path.join(tmp, tag)
    db = os.path.join(root, DB_DIR)
    os.makedirs(db, exist_ok=True)
    with open(os.path.join(db, 'tables_mini.dart'), 'w', encoding='utf-8') as fh:
        fh.write(body)
    if baseline is not None:
        bp = os.path.join(root, 'tool', 'irr_baseline.json')
        os.makedirs(os.path.dirname(bp), exist_ok=True)
        with open(bp, 'w', encoding='utf-8') as fh:
            json.dump(baseline, fh, ensure_ascii=False)
        return root, bp
    return root


def _selftest() -> int:
    tmp = tempfile.mkdtemp(prefix='irr_gate_selftest_')
    rows: list[tuple[str, str, str, str]] = []
    all_ok = True

    def arm(name: str, expect: str, actual_ok: bool, actual: str):
        nonlocal all_ok
        verdict = 'PASS' if actual_ok else 'FAIL'
        if not actual_ok:
            all_ok = False
        rows.append((name, expect, actual, verdict))

    try:
        # 臂 1：紧邻注释 @irreversible ⇒ PASS
        body1 = (
            'class DemoTable extends Table {\n'
            '  /// @irreversible: 软移除即终态（夹具）\n'
            '  IntColumn get removedAt => integer().nullable()();\n'
            '}\n')
        root1 = _make_root(tmp, 'arm1', body1)
        rc1, rep1 = evaluate(root1)
        v1 = rep1['columns'][0]['verdict'] if rep1['columns'] else 'none'
        arm('① 有 @irreversible 声明', 'PASS', rc1 == 0 and v1 == 'declared',
            'rc=%d verdict=%s' % (rc1, v1))

        # 臂 2：无声明 ⇒ FAIL
        body2 = (
            'class DemoTable extends Table {\n'
            '  IntColumn get removedAt => integer().nullable()();\n'
            '}\n')
        root2 = _make_root(tmp, 'arm2', body2)
        rc2, rep2 = evaluate(root2)
        v2 = rep2['columns'][0]['verdict'] if rep2['columns'] else 'none'
        arm('② 无声明', 'FAIL', rc2 == 1 and v2 == 'missing_declaration',
            'rc=%d verdict=%s' % (rc2, v2))

        # 臂 3：先写含声明的 body，同目录覆写删掉声明，复测转红（翻转再复归，非臂 2 复制品）
        root3 = os.path.join(tmp, 'arm3')
        db3 = os.path.join(root3, DB_DIR)
        os.makedirs(db3, exist_ok=True)
        decl_file = os.path.join(db3, 'tables_mini.dart')
        with open(decl_file, 'w', encoding='utf-8') as fh:
            fh.write(body1)
        rc3a, rep3a = evaluate(root3)
        v3a = rep3a['columns'][0]['verdict'] if rep3a['columns'] else 'none'
        with open(decl_file, 'w', encoding='utf-8') as fh:
            fh.write(body2)
        rc3b, rep3b = evaluate(root3)
        v3b = rep3b['columns'][0]['verdict'] if rep3b['columns'] else 'none'
        arm('③ 删声明复归（先 PASS 后 FAIL）', 'FAIL',
            rc3a == 0 and v3a == 'declared'
            and rc3b == 1 and v3b == 'missing_declaration',
            '先 rc=%d %s → 后 rc=%d %s' % (rc3a, v3a, rc3b, v3b))

        # 臂 4：只有同行尾注释声明 ⇒ PASS
        body4 = (
            'class DemoTable extends Table {\n'
            '  IntColumn get removedAt => integer().nullable()(); // @irreversible: 终态\n'
            '}\n')
        root4 = _make_root(tmp, 'arm4', body4)
        rc4, rep4 = evaluate(root4)
        v4 = rep4['columns'][0]['verdict'] if rep4['columns'] else 'none'
        arm('④ 同行尾注释声明', 'PASS', rc4 == 0 and v4 == 'declared',
            'rc=%d verdict=%s' % (rc4, v4))

        # 臂 5：文件头远处注释声明 ⇒ FAIL（防洗白）
        body5 = (
            '// @irreversible: 文件头远处声明（夹具，不应洗白本列）\n'
            '// 与列定义隔着类注释与空行。\n'
            '\n'
            'class DemoTable extends Table {\n'
            '  IntColumn get removedAt => integer().nullable()();\n'
            '}\n')
        root5 = _make_root(tmp, 'arm5', body5)
        rc5, rep5 = evaluate(root5)
        v5 = rep5['columns'][0]['verdict'] if rep5['columns'] else 'none'
        arm('⑤ 文件头远处注释（防洗白）', 'FAIL', rc5 == 1 and v5 == 'missing_declaration',
            'rc=%d verdict=%s' % (rc5, v5))

        # 臂 6a：基线 reason+due ⇒ 登记，rc=0
        base_ok = {'checks': {'irreversible_fields': {'columns': {
            'demo_table.removed_at': {
                'verdict': 'missing_declaration',
                'reason': '夹具登记项：软移除终态（待精核）',
                'due': '2027-01-14'}}}}}
        root6a, bp6a = _make_root(tmp, 'arm6a', body2, base_ok)
        rc6a, rep6a = evaluate(root6a, baseline_path=bp6a)
        v6a = rep6a['columns'][0]['verdict'] if rep6a['columns'] else 'none'
        arm('⑥a 基线 reason+due 登记', 'PASS', rc6a == 0 and v6a == 'registered',
            'rc=%d verdict=%s' % (rc6a, v6a))

        # 臂 6b：基线缺 reason ⇒ exit 2
        base_bad = {'checks': {'irreversible_fields': {'columns': {
            'demo_table.removed_at': {'verdict': 'missing_declaration', 'due': '2027-01-14'}}}}}
        root6b, bp6b = _make_root(tmp, 'arm6b', body2, base_bad)
        rc6b, rep6b = evaluate(root6b, baseline_path=bp6b)
        arm('⑥b 基线缺 reason', 'rc=2', rc6b == 2, 'rc=%d' % rc6b)

        # 臂 7：空 universe ⇒ exit 1
        root7 = os.path.join(tmp, 'arm7')
        os.makedirs(root7, exist_ok=True)
        rc7, rep7 = evaluate(root7)
        arm('⑦ 空 universe', 'rc=1', rc7 == 1, 'rc=%d' % rc7)

        # 臂 8：恒真探针哨兵 ⇒ rc=1。注入恒返回「全部 declared」的假 evaluate，
        # 走真实 sentinel_check 路径；断言返回 1 且 stdout 含「哨兵异常」。
        def _fake_eval_all_declared(_root, **_kwargs):
            return 1, {'columns': [{'verdict': 'declared'}]}

        buf8 = io.StringIO()
        with contextlib.redirect_stdout(buf8):
            rc8 = sentinel_check(tmp, evaluate_fn=_fake_eval_all_declared)
        out8 = buf8.getvalue()
        arm('⑧ 恒真探针哨兵', 'rc=1',
            rc8 == 1 and '哨兵异常' in out8,
            'rc=%d 含哨兵异常=%s' % (rc8, '哨兵异常' in out8))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print('case | 期望 | 实际 | 判定')
    print('---- | ---- | ---- | ----')
    for name, expect, actual, verdict in rows:
        print('%s | %s | %s | %s' % (name, expect, actual, verdict))

    if all_ok:
        print('自检判定：PASS（%d 臂全绿）' % len(rows))
        return 0
    print('自检判定：FAIL（存在未绿臂）')
    return 1


# ──────────────────────────── 基线重生成 ────────────────────────────

def update_baseline(root: str, baseline_path: str) -> int:
    """只重算并原子写入自己的 key；其他 key 原样保留。"""
    rc, report = evaluate(root)
    if rc == 2:
        for err in report['baseline']['errors']:
            print('FAIL %s' % err)
        return 2
    due = (date.today() + timedelta(days=BASELINE_DAYS)).isoformat()
    columns_node: dict[str, dict] = {}
    for col in report['columns']:
        columns_node[col['key']] = {
            'verdict': col['verdict'],
            'reason': 'TODO: <待精核理由>',
            'due': due,
        }

    data: dict = {}
    if os.path.exists(baseline_path):
        try:
            with open(baseline_path, encoding='utf-8') as fh:
                data = json.load(fh)
            if not isinstance(data, dict):
                data = {}
        except (OSError, json.JSONDecodeError):
            data = {}
    data.setdefault('checks', {}).setdefault('irreversible_fields', {})
    data['checks']['irreversible_fields']['columns'] = columns_node

    tmp_dir = os.path.dirname(os.path.abspath(baseline_path))
    os.makedirs(tmp_dir, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=tmp_dir, suffix='.tmp')
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as fh:
            json.dump(data, fh, ensure_ascii=False, indent=1)
        os.replace(tmp_path, baseline_path)
    except OSError as exc:
        print('FAIL 基线原子写入失败：%s' % exc)
        return 2
    print('基线已重生成：%s（登记 %d 列，due=%s）'
          % (baseline_path, len(columns_node), due))
    print('⚠️ 登记项 reason 仍为 TODO，须逐条精核后回填，否则基线会腐烂')
    return 0


# ──────────────────────────── 主入口 ────────────────────────────

def _print_report(report: dict, as_json: bool, list_only: bool) -> None:
    if as_json:
        print(json.dumps(report, ensure_ascii=False, indent=1))
        return

    for err in report.get('baseline', {}).get('errors', []):
        print('FAIL %s' % err)

    cols = report['columns']
    if list_only:
        print('判定集合（%d 列，扫描 %d 文件）：' % (
            len(cols), report['discovery']['scanned_count']))
        for c in cols:
            print('  %-40s %s:%d [%s]' % (
                c['key'], c['file'], c['line'], c['set']))
        return

    for c in cols:
        if c['verdict'] == 'registered':
            print('  [基线登记] %-36s 理由：%s（到期 %s）'
                  % (c['key'], c.get('reason', ''), c.get('due', '')))
        elif c['verdict'] == 'declared':
            print('  [已声明]   %-36s @%s' % (c['key'], c['marker']))
        else:
            print('  [缺声明]   %-36s %s:%d' % (c['key'], c['file'], c['line']))

    disc = report['discovery']
    print('---- discovery ----')
    print('扫描文件 %d／清单外候选 %d' % (disc['scanned_count'], disc['candidate_count']))
    for cand in disc['candidate_files']:
        print('  [候选未扫] %s（%d 列定义）' % (cand['file'], cand['columns']))
    if disc['fallback_only']:
        print('兜底命中（未入人工名单，名单可扩点）：')
        for key in disc['fallback_only']:
            print('  · %s' % key)

    missing = [c for c in cols if c['verdict'] == 'missing_declaration']
    if report.get('baseline', {}).get('errors'):
        print('----')
        print('守卫判定：FAIL（基线 / 完整性错误，见上方 FAIL 行）')
    elif missing:
        print('----')
        print('守卫判定：FAIL（%d 项缺声明，WARN 级，须补声明或登记基线）' % len(missing))
    else:
        print('守卫判定：PASS（判定集合 %d 列均已声明或基线登记）' % len(cols))


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument('--root', default=None)
    ap.add_argument('--baseline', default=None)
    ap.add_argument('--update-baseline', default=None)
    ap.add_argument('--contract', default=None)
    ap.add_argument('--json', action='store_true')
    ap.add_argument('--selftest', action='store_true')
    ap.add_argument('--list', action='store_true')
    ap.add_argument('--strict-discovery', action='store_true')
    args = ap.parse_args(argv)

    if args.selftest:
        return _selftest()

    root = args.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    contract_path = args.contract or os.path.join(root, CONTRACT_DEFAULT)

    # 哨兵：真实运行前先跑内置夹具，判据恒真 ⇒ exit 1。临时目录跑完即清。
    sentinel_tmp = tempfile.mkdtemp(prefix='irr_gate_sentinel_')
    try:
        sc = sentinel_check(sentinel_tmp)
    finally:
        shutil.rmtree(sentinel_tmp, ignore_errors=True)
    if sc != 0:
        return sc

    if args.update_baseline:
        return update_baseline(root, args.update_baseline)

    rc, report = evaluate(root, contract_path=contract_path,
                          baseline_path=args.baseline,
                          strict_discovery=args.strict_discovery)
    _print_report(report, as_json=args.json, list_only=args.list)
    # `--list` 是检视模式，一律 rc=0；判定口径只由默认运行 / `--baseline` 承载。
    return 0 if args.list else rc


if __name__ == '__main__':
    sys.exit(main())
