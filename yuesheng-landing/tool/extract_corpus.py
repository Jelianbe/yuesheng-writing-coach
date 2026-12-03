# -*- coding: utf-8 -*-
"""
extract_corpus.py — 从 yuesheng-flutter 真源机械提取教学 Prompt 语料
                  → yuesheng-landing/site-2mqh/js/corpus.js（线上真源）
原则：逐字提取，不做转写；派生表（索引/动作映射/训练索引）按真源渲染函数在 Python 侧复刻。
对账：与 test/snapshots/skill_prompt_anchor.json 的 skillContent[id].len 逐 ID 对比长度。

用法（可从任意 cwd 运行；路径由本文件位置反推仓根）：
  python yuesheng-landing/tool/extract_corpus.py             # 写默认输出（site-2mqh）
  python yuesheng-landing/tool/extract_corpus.py --dry-run    # 只报告差异，不写盘
  python yuesheng-landing/tool/extract_corpus.py --out <path> # 覆盖输出路径
"""
import argparse, json, re, sys, io
from pathlib import Path

# ── 路径：以本文件位置反推仓根，不再依赖 cwd 与写死的绝对路径 ──────────
# 本文件位于 <仓根>/yuesheng-landing/tool/ ⇒ parents[0]=tool [1]=yuesheng-landing [2]=<仓根>
ROOT = Path(__file__).resolve().parents[2]
FLUT = ROOT / 'yuesheng-flutter'
SVC = FLUT / 'lib' / 'services'
# 默认输出 = **线上真源** site-2mqh/。
# ⚠️ 2026-12-04 修正：此前写死 site/js/corpus.js，而线上跑的是 site-2mqh/，
#    两者靠手工复制同步 —— 那正是「重跑提取器会写错目录」的成因。
DEFAULT_OUT = ROOT / 'yuesheng-landing' / 'site-2mqh' / 'js' / 'corpus.js'

# ── web 不需要的 skill：提取时排除，不进 corpus.js ────────────────────
# 依据：这 5 个 skill 属 Dart 侧 L2Mode.beginner（skill_layers.dart:64-68）与
#       L2Mode.outline（skill_layers.dart:119-122）两轨，而 web 引擎
#       site-2mqh/js/engine.js:57 明写「web 无 beginner/outline 轨」⇒ 有意不做，不是漏接。
# 实测（2026-12-04）：engine.js / site-2mqh/js/diagnose.html / config.js 对它们的
#       引用数全为 0；5 件 content UTF-8 字节合 67,684 B
#       （占整包 site-2mqh/js/corpus.js 527,160 B 的 12.84%）。
# 维护：新增 web 不做的轨时在此登记，否则下次重跑孤儿会原样回来。
WEB_EXCLUDED_SKILL_IDS = frozenset({
    'narrative-design', 'outline-diagnosis', 'plot-design',
    'beginner-path', 'gap-detector',
})

# ---------- Dart 字符串表达式解析 ----------

def parse_dart_string_at(text, i):
    """text[i] 起是一个 Dart 字符串字面量（r'''/'''/r''/''/r'/')。
    返回 (value, next_index)。处理：raw 标记、triple、首换行丢弃、转义。"""
    raw = False
    if text[i] == 'r':
        raw = True; i += 1
    if text.startswith("'''", i):
        q = "'''"; i += 3
    elif text.startswith('"""', i):
        q = '"""'; i += 3
    elif text[i] == "'":
        q = "'"; i += 1
    elif text[i] == '"':
        q = '"'; i += 1
    else:
        raise ValueError(f'not a string at {i}: {text[i:i+20]!r}')
    triple = len(q) == 3
    out = []
    n = len(text)
    if triple and i < n and text[i] == '\n':
        i += 1  # Dart：紧跟 opening delimiter 的换行被丢弃（raw 同样）
    while i < n:
        c = text[i]
        if c == '\\' and not raw:
            nc = text[i+1]
            mapping = {'n':'\n','t':'\t','r':'\r','\\':'\\',"'":"'",'"':'"','$':'$','b':'\b','f':'\f','v':'\v','0':'\0'}
            if nc in mapping:
                out.append(mapping[nc]); i += 2; continue
            if nc == 'u':
                m = re.match(r'\\u\{([0-9a-fA-F]+)\}', text[i:])
                if m:
                    out.append(chr(int(m.group(1),16))); i += m.end(); continue
                m = re.match(r'\\u([0-9a-fA-F]{4})', text[i:])
                if m:
                    out.append(chr(int(m.group(1),16))); i += m.end(); continue
            out.append(c); i += 1; continue
        if c == '$' and not raw:
            # 插值：$ident 或 ${expr} —— 原样保留占位，由调用方替换
            if text[i+1] == '{':
                j = text.index('}', i)
                out.append(text[i:j+1]); i = j+1; continue
            m = re.match(r'\$([A-Za-z_][A-Za-z0-9_]*)', text[i:])
            if m:
                out.append(m.group(0)); i += m.end(); continue
            out.append(c); i += 1; continue
        if text.startswith(q, i):
            return ''.join(out), i + len(q)
        out.append(c); i += 1
    raise ValueError('unterminated string')

def split_top_plus(expr):
    """按顶层 + 分段（不进引号/括号内）；相邻字符串字面量（隐式拼接）切成独立段。"""
    parts, depth, i, start, n = [], 0, 0, 0, len(expr)
    while i < n:
        c = expr[i]
        if c in ('"', "'") or (c == 'r' and expr[i+1:i+2] in ('"', "'")):
            _, i = parse_dart_string_at(expr, i)
            # 相邻字面量（仅空白相隔）→ 作为独立段（隐式 +）
            j = i
            while j < n and expr[j] in ' \t\n\r':
                j += 1
            if j < n and (expr[j] in ('"', "'") or (expr[j] == 'r' and expr[j+1:j+2] in ('"', "'"))):
                parts.append(expr[start:i]); start = i
            continue
        if c in '([{': depth += 1
        elif c in ')]}': depth -= 1
        elif c == '+' and depth == 0:
            parts.append(expr[start:i]); start = i+1
        i += 1
    parts.append(expr[start:])
    return [p.strip() for p in parts if p.strip()]

def extract_const_expr(src, name):
    """提取 `const/final String name = <expr>;` 的表达式文本（到顶层分号）。"""
    m = re.search(r'(?:^|\n)\s*(?:static\s+)?(?:const|final)\s+String\s+' + re.escape(name) + r'\s*=', src)
    if not m:
        return None
    i = m.end()
    n = len(src); depth = 0
    while i < n:
        c = src[i]
        if c in ('"', "'") or (c == 'r' and src[i+1:i+2] in ('"', "'")):
            _, i = parse_dart_string_at(src, i)
            continue
        if c in '([{': depth += 1
        elif c in ')]}': depth -= 1
        elif c == ';' and depth == 0:
            return src[m.end():i].strip()
        i += 1
    raise ValueError(f'no terminator for {name}')

def eval_expr(expr, consts, render):
    """求值常量表达式：字面量 / 标识符 / joinSegments([...]) / 顶层 + 拼接。"""
    # joinSegments([kA, kB, ...]) → 以 '\n\n' 连接段常量
    m = re.match(r'^joinSegments\(\[(.*)\]\)$', expr.strip(), re.S)
    if m:
        items = [x.strip().rstrip(',') for x in m.group(1).split(',') if x.strip().rstrip(',')]
        return '\n\n'.join(consts[x] for x in items)
    out = []
    for part in split_top_plus(expr):
        if part.startswith(("r'", 'r"', "'", '"', 'r"', "'''", 'r\'\'\'')):
            v, _ = parse_dart_string_at(part, 0)
            out.append(render(v) if render else v)
        else:
            # 标识符（可带 .length.toString() 等）
            ident = part.strip()
            m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)(\??\.\w+\(.*\))?$', ident)
            if m and m.group(1) in consts:
                out.append(consts[m.group(1)])
            else:
                raise ValueError(f'cannot eval expr part: {part[:80]!r}')
    return ''.join(out)

# ---------- 1. 症候注册表 ----------

def parse_registry():
    # ⚠️ 2026-12-04 修：注册表记录字面量已按 R-019 拆成四片 `part of` 分册
    #   （syndrome_registry_records_p1..p4.dart），宿主 syndrome_registry.dart 只剩
    #   拼接（`..._syndromeRegistryP1` 等）与派生 getter。
    #   旧写法只读宿主 ⇒ 命中 0 条 ⇒ 提取器整体失效（旧副本 outputs/web-rework/
    #   同样失效，非本次引入）。故：常量仍从宿主读，记录字面量从分片读。
    host = (SVC / 'syndrome_registry.dart').read_text(encoding='utf-8')
    shards = sorted(SVC.glob('syndrome_registry_records_p*.dart'))
    src = host + ''.join(p.read_text(encoding='utf-8') for p in shards)
    records = []
    for m in re.finditer(r'SyndromeRecord\((.*?)\n  \),', src, re.S):
        body = m.group(1)
        rec = {}
        for fm in re.finditer(r"(\w+):\s*(\[[^\]]*\]|'[^']*'|[\w.]+)", body):
            k, v = fm.group(1), fm.group(2)
            if v.startswith('['):
                rec[k] = re.findall(r"'([^']*)'", v)
            elif v.startswith("'"):
                rec[k] = v[1:-1]
            else:
                rec[k] = v  # 枚举/bool
        records.append(rec)
    # 枚举值归一化：`MaxAttemptsGroup.expression` → `expression`（\w+ 在 '.' 截断）
    for rec in records:
        for k in ('type', 'level', 'group', 'presentationGroup', 'quantityTag'):
            if k in rec and isinstance(rec[k], str) and '.' in rec[k]:
                rec[k] = rec[k].split('.')[-1]
    if not records:
        # fail-closed：真源结构再变时宁可报错，也不静默产出空语料
        raise RuntimeError(
            'parse_registry: 0 条 SyndromeRecord —— 真源结构可能又变了。'
            f'已扫 {len(shards)} 个分片: {[p.name for p in shards]}')
    # kNonDiagnosableSyndromeIds（仍在宿主，不随记录分片）
    nd = []
    m = re.search(r'kNonDiagnosableSyndromeIds\s*=\s*\{(.*?)\}', host, re.S)
    if m:
        nd = re.findall(r"'(P\d{3})'", m.group(1))
    ids = [r['id'] for r in records]
    return records, ids, nd

# ---------- 2. 渲染函数（复刻真源，逐字格式） ----------

ACTION_SHORT_NAMES = {
 'A001':'缩小范围','A002':'回归主角','A003':'五问法','A004':'现实锚点','A005':'动作链','A006':'感官全开',
 'A007':'一句话冲突','A008':'对话瘦身','A009':'节奏变速','A010':'角色盲写','A011':'场景裁剪','A012':'伏笔追踪',
 'A013':'情节复盘','A014':'情感校准','A015':'人设审查','A016':'高频词清扫','A017':'回指锚定','A018':'视线排序',
 'A019':'句式重排','A020':'声线锚定','A021':'积累释放对照','A022':'金手指代价盘点','A023':'密度修剪',
 'A024':'代价赌注清单','A025':'决策点标注','A026':'升级对照'}
TECH_SHORT_NAMES = {
 'T001':'动态描写公式','T002':'感官交织法','T003':'核心信息提取','T004':'角色独白检测','T005':'人味三问法',
 'T006':'特征性对话法','T007':'意外测试法','T008':'因果动作链','T009':'欲望三层法','T010':'信息投喂检测',
 'T011':'角色中介法','T012':'视角锚定法','T013':'潜台词法','T014':'声线分立法','T015':'对话节奏法',
 'T016':'对白动作插入法','T017':'悬念伏笔法','T018':'欲扬先抑法','T019':'线性变奏法','T020':'借景抒情法',
 'T021':'动静烘托法','T022':'场景概述交替法','T023':'句速控制法','T024':'钩子开篇法','T025':'余韵收束法',
 'T026':'伏笔回收法','T027':'高潮阶梯法','T028':'反转设计法','T029':'过渡桥接法','T030':'人设锚定法',
 'T031':'氛围构建法','T032':'动机链四问'}

def r_training_index_row(s):
    return f"| {s['id']} | {s['shortName']} | {s['trainingLine']} |"

def r_action_row(s, display):
    acts = s['actions']
    primary = f"{acts[0]} {ACTION_SHORT_NAMES.get(acts[0],'')}"
    alt = '—' if len(acts) <= 1 else ' / '.join(f"{a} {ACTION_SHORT_NAMES.get(a,'')}" for a in acts[1:])
    return f"| {s['id']} {display} | {primary} | {alt} |"

def r_v2_action_row(s):
    # 真源 syndrome_record.dart:203 `String get v2ActionDisplayName => v2ActionName ?? shortName;`
    # ⚠️ 2026-12-04 修：原实现回退到 s['name']（错）+ 用 `or`（与 Dart 的 `??` 不等价）。
    #   name 与 shortName 不同的恰 3 条：P033 +5 / P034 +7 / P035 +1 = 累计 +13，
    #   正是实测 4899 - 锚点 4886 的差值。
    #   `??` 语义：只有 key 缺失或值为 None 才回退；空串**不回退**。故用显式 None 判定。
    return r_action_row(s, s['v2ActionName'] if s.get('v2ActionName') is not None else s['shortName'])

def r_syndrome_index_row(s):
    return f"| {s['id']} | {s['keyword']} | {s['oneLine']} |"

def r_max_attempts_ids(records, group):
    gmap = {'expression':'expression','structure':'structure','deep':'deep'}
    return '/'.join(s['id'] for s in records if s['group'] == gmap[group])

def r_technique_map_row(s):  # 手册尾表 | ID 症候名 | 首选技法 |
    t = s['techniques'][0]
    return f"| {s['id']} {s['shortName']} | {t} {TECH_SHORT_NAMES.get(t,'')} |"

def r_l2_primary(s):
    t = s['techniques'][0]
    return f"{t} {TECH_SHORT_NAMES.get(t,'')}"

def r_l2_alt_column(s):
    alts = s['techniques'][1:]
    if not alts: return '—'
    slash_group = {'P004','P005','P006','P007','P009'}
    if s['id'] in slash_group: return '/'.join(alts)
    named_group = {'P001','P002','P013','P019','P020','P021','P005','P022','P023','P024','P025','P009','P004','P026','P027','P007','P028','P029'}
    if s['id'] in named_group:
        return '、'.join(f"{t} {TECH_SHORT_NAMES.get(t,'')}" for t in alts)
    return '、'.join(alts)

def r_l2_technique_map_row(s):
    return f"| {s['id']} | {r_l2_primary(s)} | {r_l2_alt_column(s)} |"

def exclude_non_diagnosable(content, nd_ids):
    if not nd_ids: return content
    v2row = re.compile(r'^\| (P\d{3}) [^|]+ \| A\d{3} ')
    return '\n'.join(l for l in content.split('\n')
                     if not (lambda m: m and m.group(1) in nd_ids)(v2row.match(l)))

# ---------- 3. Skill 分片解析 ----------

def parse_skills(records, ids, nd):
    render = lambda v: substitute_interpolation(v, records, ids)
    # 第一遍：收集 skills 分片文件中的字符串常量（私有 _x 与公共段资源 kApSeg*/kCrSeg*）
    consts = {}
    extra_files = sorted(SVC.glob('skills_*.dart')) + [SVC / 'skill_registry.dart']
    for f in extra_files:
        src = f.read_text(encoding='utf-8')
        for cm in re.finditer(r'(?:const|final)\s+String\s+(_?\w+)\s*=\s*(?=[\'"r])', src):
            name = cm.group(1)
            expr = extract_const_expr(src, name)
            try:
                consts[name] = eval_expr(expr, consts, render)
            except ValueError:
                pass  # 二遍解析后重试
        # getter 形态：String get _name => expr;
        for gm in re.finditer(r'String\s+get\s+(_\w+)\s*=>', src):
            name = gm.group(1)
            i = gm.end()
            j = src.index(';', i)
            try:
                consts[name] = eval_expr(src[i:j].strip(), consts, render)
            except ValueError:
                pass
    # 第二遍：Skill 块
    skills = {}
    for f in sorted(SVC.glob('skills_*.dart')):
        src = f.read_text(encoding='utf-8')
        for m in re.finditer(r"Skill\(\s*meta:\s*SkillMeta\(\s*id:\s*'([^']+)',\s*group:\s*'([^']+)',\s*promptStyle:\s*PromptStyle\.(\w+),\s*\),\s*(?://[^\n]*\n\s*)*content:\s*", src):
            sid, group, style = m.group(1), m.group(2), m.group(3)
            i = m.end()
            # 找 content 表达式终点：顶层 `,\n  );` 或 `);\n`（Skill 调用收尾）
            depth, j = 0, i
            in_str = None
            n = len(src)
            end = None
            while j < n:
                c = src[j]
                if in_str:
                    if c == '\\': j += 2; continue
                    if src.startswith(in_str, j):
                        if len(in_str) == 1: in_str = None; j += 1
                        else: in_str = None; j += 3
                        continue
                    j += 1; continue
                if src.startswith("r'''", j) or src.startswith('r"""', j):
                    in_str = src[j+4:j+7]; j += 4; continue
                if src.startswith("'''", j) or src.startswith('"""', j):
                    in_str = src[j:j+3]; j += 3; continue
                if c in ("'", '"'):
                    in_str = c; j += 1; continue
                if c in '([{': depth += 1
                elif c in ')]}':
                    if depth == 0 and c == ')':
                        end = j; break
                    depth -= 1
                elif c == ',' and depth == 0:
                    end = j; break
                j += 1
            expr = src[i:end].strip()
            if expr.startswith(('r', "'", '"')):
                value, _ = parse_dart_string_at(src, i)
                content = substitute_interpolation(value, records, ids)
            else:
                content = eval_expr(expr, consts, render)
            skills[sid] = {'group': group, 'style': style, 'content': content}
    # 排除 web 不需要的 skill（依据见文件头 WEB_EXCLUDED_SKILL_IDS）。
    # 必须**显式打印**：否则排除是静默的，后人无法从输出判断孤儿为何消失。
    dropped = sorted(sid for sid in skills if sid in WEB_EXCLUDED_SKILL_IDS)
    for sid in dropped:
        del skills[sid]
    print(f'excluded by WEB_EXCLUDED_SKILL_IDS: {len(dropped)} 件 ({", ".join(dropped)})')
    stale = sorted(WEB_EXCLUDED_SKILL_IDS - set(dropped))
    if stale:
        # 表里登记了、真源已无该 id ⇒ 表过期，提示维护（不中断）
        print(f'  [warn] WEB_EXCLUDED_SKILL_IDS 中 {len(stale)} 件在真源里已不存在: {", ".join(stale)}')
    return skills

def substitute_interpolation(v, records, ids):
    v = v.replace('${kSyndromeIds.length}', str(len(ids)))
    v = v.replace('${kSyndromeIds.first}', ids[0]).replace('${kSyndromeIds.last}', ids[-1])
    v = v.replace("${kSyndromeRegistry.map(_trainingIndexRow).join('\\n')}",
                  '\n'.join(r_training_index_row(s) for s in records))
    v = v.replace("${kSyndromeRegistry.map(_v2ActionRow).join('\\n')}",
                  '\n'.join(r_v2_action_row(s) for s in records))
    for g in ('expression', 'structure', 'deep'):
        v = v.replace(f'${{_maxAttemptsIds(MaxAttemptsGroup.{g})}}', r_max_attempts_ids(records, g))

    # `$identifier`（无花括号）形态 —— 真源里存在但本函数原先完全没有处理分支。
    # 真源 skill_registry.dart:162 `String get _syndromeIdRange => '${kSyndromeIds.first}-${kSyndromeIds.last}';`
    # 被 skills_l1_core_p3.dart:248 以 `$_syndromeIdRange` 引用 ⇒ 运行期求值为 `P001-P039`。
    # 未替换时该 17 字符字面量会原样进产物，与锚点差 -8（实测 2057 vs 2049）。
    ident_getters = {
        '_syndromeIdRange': f'{ids[0]}-{ids[-1]}',
    }
    for name, value in ident_getters.items():
        v = re.sub(r'(?<![\\$])\$' + re.escape(name) + r'\b', value.replace('\\', r'\\'), v)

    # 残余插值即未知形态，报错。
    # ⚠️ 原实现只把 `${...}` 的命中拿去 raise（`leftovers` 只匹配花括号形态），
    # 于是 `$identifier` 被检测到却因 leftovers 为空而**静默放行** —— 校验点失了牙。
    # 现改为：两个检测条件任一成立即 raise，且消息同时列出两种形态的命中 token。
    leftover_braced = re.findall(r'\$\{[^}]*\}', v)[:3]
    leftover_bare = re.findall(r'(?<![\\$])\$[A-Za-z_]\w*', v)[:3]
    if leftover_braced or leftover_bare:
        raise ValueError(
            f'unresolved interpolation: braced={leftover_braced} bare={leftover_bare}'
        )
    return v

# ---------- 4. KB 常量与复合内容 ----------

def build_kb(records, ids, nd):
    consts = {}
    # 简单常量：syndrome_kb_content.dart / technique_kb_content*.dart / intervention_value.dart
    for fname in ['syndrome_kb_content.dart', 'technique_kb_content.dart',
                  'technique_kb_content_lib_1.dart', 'technique_kb_content_lib_2.dart',
                  'technique_kb_content_lib_3.dart', 'intervention_value.dart']:
        p = SVC / fname
        if not p.exists(): continue
        src = p.read_text(encoding='utf-8')
        for cm in re.finditer(r'(?:const|final)\s+String\s+(_?k[A-Za-z0-9_]+)\s*=\s*(?=[\'"r])', src):
            name = cm.group(1)
            expr = extract_const_expr(src, name)
            try:
                consts[name] = eval_expr(expr, consts, None)
            except ValueError as e:
                print(f'  [warn] {name}: {e}')
    # 手册 body 分片（私有）
    bodies = {}
    for f in sorted(SVC.glob('syndrome_kb_content_manual_*.dart')):
        src = f.read_text(encoding='utf-8')
        for cm in re.finditer(r'const\s+String\s+(_\w+)\s*=\s*(?=[\'"r])', src):
            name = cm.group(1)
            expr = extract_const_expr(src, name)
            bodies[name] = eval_expr(expr, consts, None)
    for f in sorted(SVC.glob('technique_kb_content_lib_*.dart')):
        src = f.read_text(encoding='utf-8')
        for cm in re.finditer(r'const\s+String\s+(_\w+)\s*=\s*(?=[\'"r])', src):
            name = cm.group(1)
            expr = extract_const_expr(src, name)
            bodies[name] = eval_expr(expr, consts, None)
    consts.update(bodies)

    # 插值常量回填：footer 内嵌 $kInterventionValueS3Criteria / $kFormFieldCriteria
    for kref, vref in (('kInterventionValueS3Criteria', None), ('kFormFieldCriteria', None)):
        if vref is None and kref in consts:
            for tgt in list(consts.keys()):
                if f'${kref}' in consts[tgt] and tgt != kref:
                    consts[tgt] = consts[tgt].replace(f'${kref}', consts[kref])

    # buildSyndromeIndexContent：header + rows + '\n' + footer + '\n' + adr
    rows = '\n'.join(r_syndrome_index_row(s) for s in records)
    idx = consts['_kIndexHeader'] + rows + '\n' + consts['_kIndexFooter'] + '\n' + consts['_kIndexAdrBlocks']

    # kSyndromeManualContent 组装（读真源拼接顺序）
    src = (SVC / 'syndrome_kb_content.dart').read_text(encoding='utf-8')
    expr = extract_const_expr(src, 'kSyndromeManualContent')
    manual = eval_manual_concat(expr, consts, records, ids)

    # technique index：读 build 函数真源拼接
    tsrc = (SVC / 'technique_kb_content.dart').read_text(encoding='utf-8')
    texpr = extract_const_expr(tsrc, 'kTechniqueIndexContent')
    tech_index = eval_manual_concat(texpr, consts, records, ids)

    # technique library composite
    lexpr = extract_const_expr(tsrc, 'kTechniqueLibraryContent')
    tech_lib = eval_manual_concat(lexpr, consts, records, ids)

    return idx, manual, tech_index, tech_lib, consts

def eval_manual_concat(expr, consts, records, ids):
    parts = split_top_plus(expr)
    out = []
    for part in parts:
        part = part.strip()
        if part.startswith(('r', "'", '"')):
            v, _ = parse_dart_string_at(part, 0)
            v = v.replace("''' + kSyndromeIds.length.toString() + '''", '')  # safety
            out.append(substitute_interpolation_kb(v, records, ids))
        elif 'kSyndromeIds.length.toString()' in part:
            out.append(str(len(ids)))
        elif '.map(_syndromeIndexRow)' in part:
            out.append('\n'.join(r_syndrome_index_row(s) for s in records))
        elif '.map(_techniqueMapRow)' in part:
            out.append('\n'.join(r_technique_map_row(s) for s in records))
        elif '.map(_l2TechniqueMapRow)' in part:
            out.append('\n'.join(r_l2_technique_map_row(s) for s in records))
        elif '_typeLookupTable()' in part:
            tmap = {'motivationDeficit':'motivation_deficit','expressiveDeficit':'expressive_deficit',
                    'structuralDisorder':'structural_disorder','commercialAppeal':'commercial_appeal'}
            order = ['motivationDeficit','expressiveDeficit','structuralDisorder','commercialAppeal']
            lines = []
            for t in order:
                for s in records:
                    if s['type'] == t:
                        v1n = s.get('v1ActionName') or s['name']
                        lines.append(f"| {tmap[t]} | {s['id']} {v1n} | {s['typeLine']} |")
            out.append('\n' + '\n'.join(lines))
        elif '.map(_typeLookupRow)' in part:
            tmap = {'motivationDeficit':'motivation_deficit','expressiveDeficit':'expressive_deficit',
                    'structuralDisorder':'structural_disorder','commercialAppeal':'commercial_appeal'}
            order = ['motivationDeficit','expressiveDeficit','structuralDisorder','commercialAppeal']
            lines = []
            for t in order:
                for s in records:
                    if s['type'] == t:
                        v1n = s.get('v1ActionName') or s['name']
                        lines.append(f"| {tmap[t]} | {s['id']} {v1n} | {s['typeLine']} |")
            out.append('\n' + '\n'.join(lines))
        elif '.map(_v2ActionRow)' in part or '.map(_trainingIndexRow)' in part:
            fn = '_v2ActionRow' if '_v2ActionRow' in part else '_trainingIndexRow'
            f = r_v2_action_row if fn == '_v2ActionRow' else r_training_index_row
            out.append('\n'.join(f(s) for s in records))
        elif part.startswith('_') and part in consts:
            out.append(consts[part])
        elif part.startswith('k') and part in consts:
            out.append(consts[part])
        else:
            raise ValueError(f'manual concat part unresolved: {part[:100]!r}')
    return ''.join(out)

def substitute_interpolation_kb(v, records, ids):
    v = v.replace('${kSyndromeIds.length}', str(len(ids)))
    if '${' in v:
        raise ValueError(f'KB interpolation left: {re.findall(r"\\$\\{[^}]*\\}", v)[:3]}')
    return v

# ---------- 5. dispatcher / chat_service 常量 ----------

def parse_dispatcher_consts():
    src = (SVC / 'skill_dispatcher.dart').read_text(encoding='utf-8')
    out = {}
    for name, key in [('_kPromptBoundary','promptBoundary'), ('_kPositionGuidance','positionGuidance'),
                      ('_kDiagnosisSceneFirst','diagnosisSceneFirst')]:
        expr = extract_const_expr(src, name)
        out[key] = eval_expr(expr, {}, None)
    cs = (SVC / 'chat_service.dart').read_text(encoding='utf-8')
    expr = extract_const_expr(cs, 'kDiagnosisProtocolSuffix')
    out['diagnosisProtocolSuffix'] = eval_expr(expr, {}, None)
    # syndrome_knowledge_base.dart 的首轮判据常量
    kb = (SVC / 'syndrome_knowledge_base.dart').read_text(encoding='utf-8')
    m = re.search(r"kFirstRoundCriteriaIds\s*=\s*\[([^\]]*)\]", kb)
    out['firstRoundCriteriaIds'] = re.findall(r"'(P\d{3})'", m.group(1))
    expr = extract_const_expr(kb, '_kFirstRoundP034Exemptions')
    out['firstRoundP034Exemptions'] = eval_expr(expr, {}, None)
    # 首轮判据 header：限定在 buildFirstRoundCriteriaBlock 函数体内
    fb = kb[kb.index('buildFirstRoundCriteriaBlock'):]
    m = re.search(r"const header\s*=\s*('(?:[^'\\]|\\.)*')", fb)
    hdr, _ = parse_dart_string_at(m.group(1), 0)
    out['firstRoundHeader'] = hdr
    # L3 header（getSyndromeContent / getTechniqueContent）
    m = re.search(r"const header\s*=\s*\n?\s*'(?:[^'\\]|\\.)*'", kb)
    m2 = re.search(r"getSyndromeContent", kb)
    out['syndromeL3Header'] = '## 活跃症候详细定义（系统注入，学员不可见）\n\n以下是你当前锁定诊断的症候的完整定义。请严格参照其中的判断原则、例外情况和诊断锚点进行后续诊断和训练。\n\n---\n\n'
    out['techniqueL3Header'] = '## 聚焦技法详细内容（系统注入，学员不可见）\n\n以下是你当前训练聚焦的技法的完整定义。请严格参照其中的技法描述、示范对比和练习模板进行教学。\n\n---\n\n'
    return out

# ---------- 6. 对账（锚点快照 len + fnv） ----------

def _fnv1a64(s):
    """复刻 skill_prompt_anchor_test.dart:227 `_fnv1a64`。

    ⚠️ 必须按 **UTF-16 码元** 逐单元异或——Dart 侧是 `for (final cu in s.codeUnits)`，
    codeUnits 即 UTF-16 码元。按 UTF-8 字节或 Python 码点算都会得到不同指纹。
    末位 `& 0x7fffffffffffffff` 与真源一致。
    """
    h = 0xcbf29ce484222325
    buf = s.encode('utf-16-le')
    units = [int.from_bytes(buf[i:i + 2], 'little') for i in range(0, len(buf), 2)]
    for cu in units:
        h ^= cu
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h & 0x7fffffffffffffff


def verify_against_anchor(skills, consts, nd):
    """逐 ID 与锚点快照的 len + fnv 对账。

    被 WEB_EXCLUDED_SKILL_IDS 排除的 id **不参与提取质量对账**：它们不在 skills 里
    是**预期结果**，不是「未提取」缺陷。若仍走 NOT-EXTRACTED 分支，每次重跑都会
    报 5 条假错误、把真实回归淹没。故单列归到 'EXCLUDED(by policy)'，
    并在 main 里单独计数打印 —— 既不混入 flagged 数，也不静默消失。

    ⚠️ 2026-12-04 增：原只比 `len`。实测负向变异暴露其局限 ——
      把 `_syndromeIdRange` 求值从 `P001-P039` 改成 `P999-P999`（等长 9 字符），
       长度不变 ⇒ **判据恒绿，捕获不到**。这正是 PRACTICES A3c ①
       「同源判据的负向变异只能落单侧」的形态。
       故补 `fnv` 指纹（锚点里本就有该字段，一直没被用上）⇒ 等长内容变化也能变红。
    """
    snap = json.loads((FLUT / 'test' / 'snapshots' / 'skill_prompt_anchor.json').read_text(encoding='utf-8'))
    sc = snap.get('skillContent', {})
    report = []
    for sid, meta in sc.items():
        if sid in ('syndrome-diagnosis-index', 'technique-library-index'):
            continue  # 虚拟索引单独对账（main 内追加）
        want = meta['len']
        if sid in WEB_EXCLUDED_SKILL_IDS:
            report.append((sid, want, None, 'EXCLUDED(by policy)'))
            continue
        if sid in skills:
            # ⚠️ 2026-12-04 修（口径两错，本批实测暴露）：
            #   ① 原用 exclude_non_diagnosable(...) 剔除后比对，但锚点量的是**未剔除原文**
            #      —— skill_prompt_anchor_test.dart:239 `'len': s.length`，取样对象是
            #      skillRegistry[id].content 原样（:260-262），不做任何剔除。
            #      比剔除后结果 ⇒ 凡是含 P 码表格行的 skill 必然差出剔除量，
            #      实测 attitude-gentle -1 / core-iron-triangle -2 / teaching-strategy -1。
            #      （剔除是**产物发射时**的动作，不是锚点口径。两者本就该不同。）
            #   ② Python `len()` = 码点数，锚点 = UTF-16 码元数。本语料含非 BMP 字符时两者不等。
            #      实测：validation-rules 码点 2048 / UTF-16 2057 / 锚点 2049。
            raw = skills[sid]['content']
            got = len(raw.encode('utf-16-le')) // 2
            want_fnv = meta.get('fnv')
            got_fnv = format(_fnv1a64(raw), 'x')
            if got != want:
                report.append((sid, want, got, 'DIFF(len)'))
            elif want_fnv is not None and got_fnv != want_fnv:
                report.append((sid, want, got, f'DIFF(fnv {got_fnv[:12]}≠{want_fnv[:12]})'))
            else:
                report.append((sid, want, got, 'OK'))
        else:
            report.append((sid, want, None, 'NOT-EXTRACTED'))
            continue
    return report

# ---------- main ----------

def _skill_id_set(text):
    """从 corpus.js 文本里抽 `  "id": {"group": ...` 的 id 集合（仅用于 dry-run 对差）。"""
    return set(re.findall(r'^  "([A-Za-z0-9_-]+)": \{"group": ', text, re.M))

def _print_diff(old_text, new_text, max_lines=40):
    """打印当前文件与提取器输出的差异摘要。长行截断到 200 字符，避免刷屏。"""
    import difflib
    old_lines, new_lines = old_text.splitlines(), new_text.splitlines()
    print(f'diff: 当前文件 {len(old_lines)} 行 / 提取器输出 {len(new_lines)} 行')
    old_ids, new_ids = _skill_id_set(old_text), _skill_id_set(new_text)
    if old_ids or new_ids:
        print(f'  skills(当前)={len(old_ids)}  skills(提取)={len(new_ids)}')
        if old_ids - new_ids:
            print(f'  将消失 {len(old_ids - new_ids)} 件: {", ".join(sorted(old_ids - new_ids))}')
        if new_ids - old_ids:
            print(f'  将新增 {len(new_ids - old_ids)} 件: {", ".join(sorted(new_ids - old_ids))}')
    diff = list(difflib.unified_diff(old_lines, new_lines, 'current', 'extracted', n=0, lineterm=''))
    # 掐掉 --- / +++ 两条头，只留有内容的行
    body = [l for l in diff if not (l.startswith('--- ') or l.startswith('+++ '))]
    shown = 0
    for line in body:
        if shown >= max_lines:
            print(f'  … 余下 {len(body) - shown} 行差异未打印（--out 到临时文件后可自行 diff 全量）')
            break
        print('  ' + (line if len(line) <= 200 else line[:200] + f'…(截断,原长 {len(line)})'))
        shown += 1
    if not body:
        print('  (无差异：当前文件与提取器输出逐行一致)')

def main(argv=None):
    ap = argparse.ArgumentParser(description='从 yuesheng-flutter 真源提取教学语料 → corpus.js')
    ap.add_argument('--out', default=str(DEFAULT_OUT), help=f'输出路径（默认线上真源 {DEFAULT_OUT}）')
    ap.add_argument('--dry-run', action='store_true',
                    help='只报告将写多少字节/多少 skill，并与现有文件对差；不写盘')
    args = ap.parse_args(argv)
    out = Path(args.out)

    records, ids, nd = parse_registry()
    print(f'registry: {len(records)} syndromes, ids {ids[0]}..{ids[-1]}, non-diagnosable {nd}')
    skills = parse_skills(records, ids, nd)
    print(f'skills parsed: {len(skills)}')
    idx, manual, tech_index, tech_lib, kb_consts = build_kb(records, ids, nd)
    disp = parse_dispatcher_consts()
    # 校验渲染行数
    assert idx.count('\n| P') >= len(records), 'index rows missing'
    assert manual.count('### P0') >= len(records) * 0.9, 'manual sections missing'
    print(f'index len={len(idx)}  manual len={len(manual)}  tech_index len={len(tech_index)}  tech_lib len={len(tech_lib)}')

    rep = verify_against_anchor(skills, disp, nd)
    # ⚠️ 2026-12-04 修：原为硬编码字面量 `6343` / `2974` 且只比 len。
    #   锚点快照里这两个虚拟索引**本就有 len + fnv 两条**，硬编码等于把手抄值
    #   当真源（真源改了提取器不会跟）。改为从锚点读取并按 fnv 校验。
    snap_sc = json.loads((FLUT / 'test' / 'snapshots' / 'skill_prompt_anchor.json')
                         .read_text(encoding='utf-8')).get('skillContent', {})
    for vid, produced in (('syndrome-diagnosis-index', idx),
                          ('technique-library-index', tech_index)):
        meta = snap_sc.get(vid)
        if meta is None:
            rep.append((vid, None, len(produced), 'NO-ANCHOR'))
            continue
        want, want_fnv = meta['len'], meta.get('fnv')
        got = len(produced.encode('utf-16-le')) // 2
        got_fnv = format(_fnv1a64(produced), 'x')
        if got != want:
            rep.append((vid, want, got, 'DIFF(len)'))
        elif want_fnv is not None and got_fnv != want_fnv:
            rep.append((vid, want, got, f'DIFF(fnv {got_fnv[:12]}≠{want_fnv[:12]})'))
        else:
            rep.append((vid, want, got, 'OK'))
    excluded = [r for r in rep if r[3] == 'EXCLUDED(by policy)']
    bad = [r for r in rep if r[3] != 'OK' and r[3] != 'EXCLUDED(by policy)']
    real = [r for r in rep if r[3] == 'OK' or r[3].startswith('DIFF') or r[3] == 'NO-ANCHOR']
    print(f'anchor verify(+indexes): {len(rep)} entries = {len(real)} 实比 + {len(excluded)} 排除,'
          f' {len(bad)} flagged'
          f'（排除项按 WEB_EXCLUDED_SKILL_IDS 有意不为，不计入 flagged）')
    for sid, want, got, st in bad:
        print(f'  [{st}] {sid}: anchor={want} got={got}')

    # 发射 JS
    def js_str(s):
        return json.dumps(s, ensure_ascii=False)
    skills_js = ',\n'.join(f'  {json.dumps(k)}: {{"group": {json.dumps(v["group"])}, "content": {js_str(v["content"])}}}' for k, v in sorted(skills.items()))
    body = f'''// corpus.js — 由 yuesheng-landing/tool/extract_corpus.py 从 yuesheng-flutter 真源机械提取
// 提取时间：见 git;真源：lib/services/skills_*.dart + syndrome/technique KB + skill_dispatcher.dart + chat_service.dart
// 逐字提取；派生表按真源渲染函数复刻。勿手改本文件（改真源后重跑提取器）。
'use strict';

const CORPUS = {{
  syndromes: {{
    ids: {js_str(ids)},
    nonDiagnosable: {js_str(nd)},
    firstRoundCriteriaIds: {js_str(disp['firstRoundCriteriaIds'])},
    actionShortNames: {js_str(ACTION_SHORT_NAMES)},
    techniqueShortNames: {js_str(TECH_SHORT_NAMES)},
  }},
  skills: {{
{skills_js}
  }},
  syndromeIndex: {js_str(idx)},
  syndromeManual: {js_str(manual)},
  techniqueIndex: {js_str(tech_index)},
  techniqueLibrary: {js_str(tech_lib)},
  consts: {{
    promptBoundary: {js_str(disp['promptBoundary'])},
    positionGuidance: {js_str(disp['positionGuidance'])},
    diagnosisSceneFirst: {js_str(disp['diagnosisSceneFirst'])},
    diagnosisProtocolSuffix: {js_str(disp['diagnosisProtocolSuffix'])},
    firstRoundHeader: {js_str(disp['firstRoundHeader'])},
    firstRoundP034Exemptions: {js_str(disp['firstRoundP034Exemptions'])},
    syndromeL3Header: {js_str(disp['syndromeL3Header'])},
    techniqueL3Header: {js_str(disp['techniqueL3Header'])},
  }},
}};
'''
    n_bytes = len(body.encode('utf-8'))
    print(f'output target: {out}')
    print(f'will write: {len(skills)} skills, {n_bytes} bytes')

    if args.dry_run:
        print('--- dry-run：未写盘 ---')
        if out.exists():
            _print_diff(out.read_text(encoding='utf-8'), body)
        else:
            print(f'  目标文件不存在（{out}）⇒ 首次生成，无差异可比')
        return 0

    out.parent.mkdir(parents=True, exist_ok=True)
    # ⚠️ 2026-12-04 修：必须显式 newline='\n'。
    #   根 .gitattributes 是 `* text=auto eol=lf`（W-05 · 2026-10-15 舰长裁定全仓 LF），
    #   而 Path.write_text 在 Windows 上默认按 os.linesep 把 \n 转成 \r\n
    #   ⇒ 写出 61 处 CRLF，与仓库口径冲突，git 会警告 "CRLF will be replaced by LF"
    #   并在下次 checkout 静默改写文件（字节数随之变化，破坏已验读数）。
    with out.open('w', encoding='utf-8', newline='\n') as fh:
        fh.write(body)
    buf = out.read_bytes()
    print(f'written: {out} ({len(buf)} bytes, crlf={buf.count(bytes([13, 10]))})')
    return 0

if __name__ == '__main__':
    sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
    sys.exit(main())
