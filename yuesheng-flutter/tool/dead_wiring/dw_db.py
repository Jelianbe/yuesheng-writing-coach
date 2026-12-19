# -*- coding: utf-8 -*-
"""dw_db.py — KV 键与 drift 列活性扫描。纯标准库。"""
import re

from dw_code import _line_no

KV_REPO_REL = 'lib/data/repositories/app_state_repository.dart'
KV_WRITE_LIT = re.compile(r"setValue\(\s*'([^']+)'|key\s*:\s*'([^']+)'")
KV_READ_LIT = re.compile(r"getValue\(\s*'([^']+)'|\.key\s*\.\s*equals\(\s*'([^']+)'")
KV_WRITE_CONST = re.compile(r"setValue\(\s*(\w+Key\w*)|key\s*:\s*(\w+Key\w*)")
KV_READ_CONST = re.compile(r"getValue\(\s*(\w+Key\w*)|\.key\s*\.\s*equals\(\s*(\w+Key\w*)")


def _pick(m):
    """取正则两个顺序组里非空的那个。"""
    return next((g for g in m.groups() if g), None)


def scan_kv(files, const_map):
    entries = []
    repo = next((f for f in files if f['rel'] == KV_REPO_REL), None)
    if repo is None:
        return entries
    # key -> {'writes':[(rel,line)], 'reads':[(rel,line)], 'const':bool}
    keys = {}
    # 在整段文本上 finditer（`setValue(\n  'key', ...)` 是换行参数，逐行匹配会漏写侧）；
    # 行号由匹配起点之前的换行数推出。
    code = repo['code']

    def _add(acc_key, side, lit, is_const, ln):
        if not lit or '$' in lit:
            return
        slot = keys.setdefault(lit, {'writes': [], 'reads': [], 'const': False})
        slot[side].append((repo['rel'], ln))
        slot['const'] = slot['const'] or is_const

    for m in KV_WRITE_LIT.finditer(code):
        _add(None, 'writes', _pick(m), False, _line_no(code, m.start()))
    for m in KV_READ_LIT.finditer(code):
        _add(None, 'reads', _pick(m), False, _line_no(code, m.start()))
    for m in KV_WRITE_CONST.finditer(code):
        _add(None, 'writes', const_map.get(_pick(m)), True, _line_no(code, m.start()))
    for m in KV_READ_CONST.finditer(code):
        _add(None, 'reads', const_map.get(_pick(m)), True, _line_no(code, m.start()))

    for name, acc in sorted(keys.items()):
        writes, reads = acc['writes'], acc['reads']
        if writes and not reads:
            verdict = 'write_only'
            conf = 'medium' if acc['const'] else 'high'
        elif reads and not writes:
            verdict = 'read_only'
            conf = 'medium' if acc['const'] else 'high'
        else:
            continue  # 两侧都有 → 接线存活，不报
        entries.append({
            'type': 'kv', 'name': name, 'verdict': verdict,
            'confidence': conf,
            'writes': ['%s:%d' % (r, ln) for r, ln in writes],
            'reads': ['%s:%d' % (r, ln) for r, ln in reads],
        })
    return entries


# ─────────────────────────────────────────────────────────────────────
# 四、类别 2：drift 列
#
# 声明：`TextColumn get id => text()();` 同族（Int/Bool/DateTime/Real）。
# 引用扫描排除：表定义文件 tables_*.dart 与生成物 database.g.dart。
#   · 写点：`col:`（Companion insert / companion 构造里的字段赋值）；
#   · 读点：`.col`（点号访问，投影 / where / 取值）；

COL_DECL_RE = re.compile(
    r'(TextColumn|IntColumn|BoolColumn|DateTimeColumn|RealColumn)\s+get\s+(\w+)\s*=>')

# 撞名高发的通用词：出现在局部变量、map 键、诊断文案里的概率远高于列访问，
# 一律压到 low 档、不进判据。误报源以这一档为主。
COL_GENERIC = {
    'id', 'title', 'content', 'status', 'description', 'genre', 'language',
    'tags', 'type', 'name', 'key', 'value', 'count', 'createdat', 'updatedat',
    'sortorder', 'error', 'message', 'note', 'label', 'code', 'volumeid',
    'manuscriptid', 'chapterid', 'sessionid', 'personaid', 'contentjson',
}


def scan_columns(files):
    def_files, ref_files = [], []
    for f in files:
        if f['rel'].startswith('lib/data/database/tables_') or \
                f['rel'].endswith('database/tables.dart'):
            def_files.append(f)
        elif f['rel'].endswith('database.g.dart'):
            continue  # 生成物不扫（build_runner 产出，人工不可改）
        elif not f['rel'].startswith('lib/'):
            continue  # 引用面限定 lib/（test/ 内的夹具引用不计入活性）
        else:
            ref_files.append(f)

    cols = {}
    for f in def_files:
        for m in COL_DECL_RE.finditer(f['code']):
            cols.setdefault(m.group(2), {'writes': [], 'reads': [],
                                         'where_only': True})

    # 单遍分词：每行先抓 `标识符:`（写点）与 `.标识符`（读点），再查列名字典。
    # 旧实现是「列 × 文件 × 行」三层 re.search，167 列 × 上千文件分钟级卡死；
    # 改成一行一次 finditer，字典查表命中即记。串内 JSON 键仍会被 `标识符:` 捞到，
    # 属残余误报（见 README 盲区 DB 列），由 low 档兜底。
    WRITE_TOKEN = re.compile(r'\b(\w+)\s*:')
    # 读点 = `.字段` 访问；排除 `.方法(`（如 config.isEnabled(...)）——
    # 那是别的对象上的同名方法，不是 drift 列读取，撞名会造成假读点（假绿）。
    READ_TOKEN = re.compile(r'\.(\w+)(?!\s*\()')
    for f in ref_files:
        for ln, line in enumerate(f['code'].split('\n'), start=1):
            for m in WRITE_TOKEN.finditer(line):
                acc = cols.get(m.group(1))
                if acc is not None:
                    acc['writes'].append((f['rel'], ln))
            for m in READ_TOKEN.finditer(line):
                acc = cols.get(m.group(1))
                if acc is not None:
                    acc['reads'].append((f['rel'], ln))
                    if not ('where' in line or 'equals' in line):
                        acc['where_only'] = False

    entries = []
    for col, acc in sorted(cols.items()):
        writes, reads = acc['writes'], acc['reads']
        if writes and reads:
            continue  # 两侧都有
        if not writes and not reads:
            verdict = 'unreferenced'  # 声明了但表定义之外零引用
        elif writes:
            verdict = 'write_only'
        else:
            verdict = 'read_only'
        low = col.lower() in COL_GENERIC
        if verdict == 'unreferenced':
            conf = 'low'
        elif low:
            conf = 'low'
        elif writes and not reads:
            conf = 'high' if len(writes) >= 2 else 'medium'
        elif reads and not writes:
            conf = 'high' if not acc['where_only'] else 'medium'
        else:
            conf = 'low'
        note = 'read_only: where_only' if acc['where_only'] and reads else ''
        entries.append({
            'type': 'db_column', 'name': col, 'verdict': verdict,
            'confidence': conf,
            'writes': ['%s:%d' % (r, ln) for r, ln in writes],
            'reads': ['%s:%d' % (r, ln) for r, ln in reads],
            'note': note,
        })
    return entries


# ─────────────────────────────────────────────────────────────────────
# 五、类别 3：Provider / notifier 状态
#
# 声明形态：`xxxProvider = StateNotifierProvider<Store, State>(...)`、
# `NotifierProvider` / `AsyncNotifierProvider` / `StateProvider` / `Provider` 等。
# notifier 类：`class X extends StateNotifier<State>` 等同族。
#   · 写点：notifier 类体内 `state =` / `state.copyWith`；外部 `<provider>.notifier)`
#     方法调用（写侧表面）。
