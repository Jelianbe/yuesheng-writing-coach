# -*- coding: utf-8 -*-
"""dw_state.py — Provider/notifier 状态与回调参数扫描。纯标准库。"""
import re

from dw_code import _line_no

PROV_RE = re.compile(
    r'(\w+Provider)\s*=\s*'
    r'(StateNotifierProvider|AsyncNotifierProvider|NotifierProvider|'
    r'StateProvider|FutureProvider|StreamProvider|Provider)'
    r'(?:\.family)?'  # family 构造：StateNotifierProvider.family<Store, State, Arg>
    r'(?:<([^,>]+)(?:,\s*([^>]+))?>)?')
CLASS_RE = re.compile(
    r'class\s+(\w+)\s+extends\s+(StateNotifier|AsyncNotifier|Notifier)<')
NOTIFIER_KINDS = {'StateNotifierProvider', 'AsyncNotifierProvider',
                  'NotifierProvider'}
# 纯值 Provider 无写侧，不计入不对称判据
VALUE_KINDS = {'FutureProvider', 'StreamProvider', 'Provider'}


def _class_body(text, open_brace):
    """从类体开括号配平到闭括号，返回闭括号下标（剥注释后文本上配平）。"""
    depth = 0
    i = open_brace
    n = len(text)
    while i < n:
        if text[i] == '{':
            depth += 1
        elif text[i] == '}':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def scan_providers(files):
    providers = []  # {name, kind, klass, rel}
    classes = {}    # klass -> {rel, start, end}
    by_rel = {f['rel']: f for f in files}
    for f in files:
        for m in PROV_RE.finditer(f['code']):
            providers.append({'name': m.group(1), 'kind': m.group(2),
                              'klass': m.group(3), 'rel': f['rel']})
        for m in CLASS_RE.finditer(f['code']):
            klass = m.group(1)
            brace = f['code'].find('{', m.end())
            end = _class_body(f['code'], brace) if brace >= 0 else -1
            classes[klass] = {'rel': f['rel'], 'start': brace, 'end': end}

    by_name = {p['name']: p for p in providers}
    # 写点 1：notifier 类体内的 state 赋值；读点 1：类体内对 state 的访问
    # （StateNotifier 在内部读 state，如 [...state, x]、List.from(state)，
    # 这本身就是读侧消费；只看外部 watch 会把这类存活 provider 误判成只写）。
    internal_writes = {p['name']: [] for p in providers}
    internal_reads = {p['name']: [] for p in providers}
    STATE_WRITE = re.compile(r'\bstate\s*=|state\.copyWith')
    STATE_TOKEN = re.compile(r'\bstate\b')
    for p in providers:
        if not p['klass'] or p['klass'] not in classes:
            continue
        cl = classes[p['klass']]
        f = by_rel.get(cl['rel'])
        if f is None or cl['end'] < 0 or not cl['rel'].startswith('lib/'):
            continue
        body = f['code'][cl['start']:cl['end']]
        base = _line_no(f['code'], cl['start'])
        for off, line in enumerate(body.split('\n')):
            if STATE_WRITE.search(line):
                internal_writes[p['name']].append((f['rel'], base + off))
            # 赋值行右侧若再出现 state（如 `state = [...state, x]`）也算读
            rhs = line.split('=', 1)[1] if '=' in line else line
            if STATE_TOKEN.search(rhs):
                internal_reads[p['name']].append((f['rel'], base + off))

    # 写点 2 / 读点：一行一次抓 `xxxProvider` 名字再查表（旧实现 provider × 行
    # 两层 re.search，慢且易撞名；改名字典单遍）。`.notifier)` 接在名字后 = 写侧
    # 表面调用；名字前出现 ref.watch(/ref.read( = 读点。
    external_notifier = {p['name']: [] for p in providers}
    reads = {p['name']: [] for p in providers}
    NAME_RE = re.compile(r'\b(\w+Provider)\b')
    # 读侧订阅：watch / read / listen 都算观察到状态（listen 是间接消费，
    # 漏掉它会把「经 listen 刷新」的存活 provider 误判成只写不读）；
    # 允许 `ref.listen<int>(...)` 带泛型实参。
    REF_BEFORE = re.compile(r'ref\.(watch|read|listen)(?:<[^>]+>)?\($')
    for f in files:
        if not f['rel'].startswith('lib/'):
            continue  # test/ 里的拼装引用不计入生产活性
        for ln, line in enumerate(f['code'].split('\n'), start=1):
            for m in NAME_RE.finditer(line):
                n = m.group(1)
                if n not in by_name:
                    continue
                after = line[m.end():m.end() + 12]
                before = line[max(0, m.start() - 40):m.start()]
                if '.notifier)' in after:
                    external_notifier[n].append((f['rel'], ln))
                elif REF_BEFORE.search(before):
                    reads[n].append((f['rel'], ln))

    entries = []
    for p in providers:
        if p['kind'] in VALUE_KINDS:
            continue  # 纯值 Provider：无写侧设计，不判不对称
        name = p['name']
        writes = internal_writes[name] + external_notifier[name]
        rds = internal_reads[name] + reads[name]
        if writes and rds:
            continue
        if not writes and not rds:
            verdict = 'unreferenced'
        elif writes:
            verdict = 'write_only'
        else:
            verdict = 'read_only'
        if p['klass'] and p['klass'] in classes:
            conf = 'high' if p['kind'] in NOTIFIER_KINDS else 'medium'
        else:
            conf = 'medium' if p['kind'] == 'StateProvider' else 'low'
        entries.append({
            'type': 'provider', 'name': name, 'verdict': verdict,
            'confidence': conf,
            'writes': ['%s:%d' % (r, ln) for r, ln in writes],
            'reads': ['%s:%d' % (r, ln) for r, ln in rds],
        })
    return entries


# ─────────────────────────────────────────────────────────────────────
# 六、类别 4：回调参数（声明了却从未 invoke / 向下传递）
#
# 参数形态：`Future<void> Function(...) onXxx`、`void Function(...) onXxx`、
# `Future<X> Function(...) onXxx`、`VoidCallback? onXxx`。
# 类体内两种「被接」的证据：
#   · invoke ：`onXxx(` / `onXxx.call(`；

CB_PARAM_RE = re.compile(
    r'(?:required\s+)?(?:final\s+)?(?:Future<void>\s+Function<[^>]*>\s*\([^)]*\)|'
    r'void\s+Function\s*\([^)]*\)|Future<\w+>\s+Function\s*\([^)]*\)|'
    r'VoidCallback\??)\s+(on\w+|\w*Callback)\b')


def scan_callbacks(files):
    entries = []
    CLASS_ABS_RE = re.compile(r'abstract\s+class\s+(\w+)[^\{]*\{')
    CLASS_RE2 = re.compile(r'class\s+(\w+)[^\{]*\{')
    for f in files:
        if not f['rel'].startswith('lib/'):
            continue  # test/ 里的 fake 实现不调内部回调，属测试双标，不算生产退化
        code = f['code']
        # 声明跨类收集：StatefulWidget 的回调字段挂在 widget 类，使用在 State 类；
        # 顶层函数参数同理（同一文件内 pass-through）。
        declared = {}   # param -> bool(显式 Function 类型)
        decl_lines = {}  # param -> 声明行号集合（裸出现时排除声明行本身）
        for pm in CB_PARAM_RE.finditer(code):
            param = pm.group(1)
            explicit = 'Function' in pm.group(0)
            declared[param] = declared.get(param, False) or explicit
            decl_lines.setdefault(param, set()).add(_line_no(code, pm.start()))
        if not declared:
            continue

        # 归属类 + 类性质：abstract 契约 / 回调包（无 build 的纯数据类）/ widget。
        class_of = {}
        class_kind = {}
        for cm in CLASS_ABS_RE.finditer(code):
            end = _class_body(code, cm.end() - 1)
            if end < 0:
                continue
            body = code[cm.end():end]
            for pm in CB_PARAM_RE.finditer(body):
                class_of.setdefault(pm.group(1), cm.group(1))
                class_kind[cm.group(1)] = 'abstract'
        for cm in CLASS_RE2.finditer(code):
            end = _class_body(code, cm.end() - 1)
            if end < 0:
                continue
            body = code[cm.end():end]
            for pm in CB_PARAM_RE.finditer(body):
                class_of.setdefault(pm.group(1), cm.group(1))
                if cm.group(1) not in class_kind:
                    class_kind[cm.group(1)] = 'bag' if 'build(' not in body else 'widget'

        refs = {p: [] for p in declared}
        for ln, line in enumerate(code.split('\n'), start=1):
            for param in declared:
                if ln in decl_lines[param]:
                    continue  # 声明行本身不算消费
                # 构造函数绑定 `this.param` 只是字段接线，不是调用/下传，先剥掉；
                # 余下裸标识符出现即算消费：覆盖 invoke(x())、relay(x: 子组件)、
                # 值侧传参(onTap: x)、positional pass-through(f(x))、widget.x。
                stripped = re.sub(r'this\.%s\b' % re.escape(param), '', line)
                if re.search(r'\b%s\b' % re.escape(param), stripped):
                    refs[param].append((f['rel'], ln))

        for param, explicit in sorted(declared.items()):
            if refs[param]:
                continue  # 已接
            klass = class_of.get(param) or '<fn>'
            kind = class_kind.get(klass, 'fn')
            if kind == 'abstract':
                conf, note = 'low', 'abstract 契约方法参数；实现类在外部，本类体内不可见'
            elif kind == 'bag':
                conf, note = 'medium', '回调包数据类；回调由生产者在类外部触发，本类体内不调'
            else:
                conf, note = ('high' if explicit else 'medium'), \
                    'declared but never invoked/relayed'
            entries.append({
                'type': 'callback',
                'name': '%s.%s' % (klass, param),
                'verdict': 'unwired_callback',
                'confidence': conf,
                'writes': [],
                'reads': [],
                'note': note,
            })
    return entries

