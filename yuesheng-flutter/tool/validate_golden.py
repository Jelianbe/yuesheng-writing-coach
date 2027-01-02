# -*- coding: utf-8 -*-
"""金标集纯校验器（零模型调用、零花费）。

依据（T-20261219-07 AC-1）
------------------------
每条金标条目必须满足：
  ① text_path 指向的正文文件存在且非空；
  ② syndrome_ids 全部 ∈ 注册表现行 ID（真源 lib/types/syndrome_registry.dart
     及其 part 分片 syndrome_registry_records_p1..p4.dart，不从脚本里猜 ID）；
  ③ primary_syndrome_id ∈ syndrome_ids；
  ④ evidence 是该条正文的**逐字子串**，长度（去空白）5–20 字；
  ⑤ id / labeler / labeled_at 字段齐全。

阴性样本（T-20270102-02，kind = healthy / style_experiment / setting_constraint）
--------------------------------------------------------------------------------
「期望不贴症候」的样本没有症候、没有锚点 —— 允许 syndrome_ids=[]、无 primary、
无 evidence，但强制 label_note 写明「为何不该贴症候」；kind 缺省 = defect（v2 旧条目
无此字段，按 defect 校验，行为不变）。

失败形态（fail-closed）
----------------------
  rc=0  全部通过；
  rc=1  存在条目级不符（逐条报出哪一条、哪一项、期望值/实测值）；
  rc=2  金标文件缺失 / 空分母 / 无法解析 —— 「没校验到」不等于「通过」。

用法：
  python tool/validate_golden.py
  python tool/validate_golden.py --golden test/golden/diagnosis/v2.json
"""
import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# 症候注册表 2026-12-22 整册下沉 types（提交 841863d2）—— 路径写死曾让本校验器
# 自那天起必然 rc=1（[FAIL] 注册表分片缺失）。真源路径 = lib/types/。
REGISTRY_PARTS = [
    ROOT / 'lib' / 'types' / f'syndrome_registry_records_p{i}.dart'
    for i in (1, 2, 3, 4)
]

REQUIRED_FIELDS = (
    'id',
    'text_path',
    'syndrome_ids',
    'primary_syndrome_id',
    'evidence',
    'labeler',
    'labeled_at',
)

# ── 样本类别（2027-01-02 · T-20270102-02）────────────────────────────────
# defect = 期望贴症候（走原有全字段契约）；其余三类 = 期望不贴症候的阴性样本，
# 是「误报率」的分母来源（只算终审态）。缺省（无 kind 键）= defect。
ITEM_KINDS = ('defect', 'healthy', 'style_experiment', 'setting_constraint')
NON_DEFECT_KINDS = ('healthy', 'style_experiment', 'setting_constraint')
NON_DEFECT_REQUIRED_FIELDS = ('id', 'text_path', 'syndrome_ids', 'labeler', 'labeled_at')

# ── 终审态契约（2026-12-21 舰长批 · DECISIONS §4-653）──────────────────────────
# 只有「人终审过」的条目才有资格进一致率分母；AI 候选一律不是终审态。
# 白名单而非黑名单：认出谁算终审，而不是只排除 'ai-unverified' ——
# 后者只要把 labeler 改个名就能混进分母（这正是 2026-12-21 翻车的形态）。
TERMINAL_LABELER_RE = re.compile(r'^(舰长|human|编辑)[-－]\d{4}-\d{2}-\d{2}$')

# 段级病灶症候：判据本体要求「成段 / 连续多段」才能成立，句级锚点装不下。
# 每条都挂判据原文行号；改这张表等于改判据语义 ⇒ 须走 R-027 报批。
# 段级病灶清单：病灶本身是**段**属性，句级锚点装不下 ⇒ 只能用段级 evidence。
# 2026-12-21 舰长追认成立（DECISIONS §4-654⒝）；每条挂判据原文行号。
# 性质是数据清单、不是 A→B 映射表 —— 改这张表等于改判据语义，须报批。
SEGMENT_LEVEL_SYNDROMES = {
    'P002': 'manual_1.dart:149(a)「≥3 条设定/背景信息成段出现（非单句带过）」',
    'P004': 'manual_1.dart:283「连续 8 句没有任何事件推进」',
    'P017': 'manual_3.dart:177「本该展开的事件/情绪/场景被一句总结带过」',
}

EVIDENCE_SCOPES = ('句', '段', '整章')


def is_terminal_labeler(labeler: object) -> bool:
    return bool(TERMINAL_LABELER_RE.match(str(labeler or '').strip()))


def split_paragraphs(body: str) -> list[str]:
    return [p for p in re.split(r'\n\s*\n', body) if p.strip()]


def contract_errors(tag: str, item: dict, body: str, ev_norm: str) -> list[str]:
    """终审条目的锚点契约：粒度必须与病灶粒度一致（只对终审条目生效）。"""
    scope = item.get('evidence_scope')
    if scope is None:
        return [f'{tag}: 契约不满足 —— 终审条目缺 evidence_scope（须声明 句/段/整章）']
    if scope not in EVIDENCE_SCOPES:
        return [f'{tag}: 契约不满足 —— evidence_scope={scope!r} 非法（只收 句/段/整章）']

    errs: list[str] = []
    sids = [s for s in (item.get('syndrome_ids') or []) if s in SEGMENT_LEVEL_SYNDROMES]
    if sids and scope == '句':
        why = '；'.join(f'{s} = {SEGMENT_LEVEL_SYNDROMES[s]}' for s in sids)
        errs.append(
            f'{tag}: 契约不满足 —— {sids} 属段级病灶（{why}），'
            f'但 evidence 是句级锚点（{item.get("evidence")!r}）'
        )

    paras = [p for p in split_paragraphs(body) if normalize(p)]
    contained = [p for p in paras if ev_norm and ev_norm in normalize(p)]
    covered = [p for p in paras if normalize(p) and normalize(p) in ev_norm]

    if scope == '段':
        if not contained:
            errs.append(f'{tag}: 契约不满足 —— 声明段级锚点，但 evidence 不在任何一整段内')
        else:
            ratio = len(ev_norm) / max(len(normalize(p)) for p in contained)
            if ratio < 0.9:
                errs.append(
                    f'{tag}: 契约不满足 —— 声明段级锚点，但 evidence 只覆盖该段 {ratio:.0%}'
                )
    if scope == '整章' and len(covered) < 2:
        errs.append(
            f'{tag}: 契约不满足 —— 声明整章锚点，但 evidence 只整段覆盖 {len(covered)} 段（须 ≥2）'
        )
    return errs


def load_registry_ids() -> set[str]:
    """从注册表 part 分片解析现行症候 ID（不硬编码 P001–P039 区间）。"""
    ids: set[str] = set()
    pat = re.compile(r"id:\s*'(P\d+)'")
    for part in REGISTRY_PARTS:
        if not part.exists():
            sys.exit(f'[FAIL] 注册表分片缺失: {part}')
        ids.update(m.group(1) for m in pat.finditer(part.read_text(encoding='utf-8')))
    return ids


def normalize(s: str) -> str:
    return re.sub(r'\s+', '', s)


def validate(golden_path: Path) -> tuple[list[str], dict]:
    errors: list[str] = []
    if not golden_path.exists():
        return [f'金标文件不存在: {golden_path}'], {}

    try:
        payload = json.loads(golden_path.read_text(encoding='utf-8'))
    except json.JSONDecodeError as e:
        return [f'金标 JSON 无法解析: {e}'], {}

    items = payload.get('items') if isinstance(payload, dict) else payload
    if not isinstance(items, list) or not items:
        return ['金标空分母：items 为空或结构不符'], {}

    registry = load_registry_ids()
    golden_dir = golden_path.parent
    bands = {'long_ge100': 0, 'short_20_99': 0, 'other': 0}
    bands_scope: dict[str, int] = {}
    term_count = {'terminal': 0}
    kind_counts = {k: 0 for k in ITEM_KINDS}
    role = payload.get('role') if isinstance(payload, dict) else None

    for idx, item in enumerate(items):
        tag = f'#{idx} {item.get("id", "<无 id>")}'
        if not isinstance(item, dict):
            errors.append(f'{tag}: 条目不是对象')
            continue

        kind = item.get('kind', 'defect')
        if kind not in ITEM_KINDS:
            errors.append(f'{tag}: kind={kind!r} 非法（只收 {"/".join(ITEM_KINDS)}）')
            kind = 'defect'
        non_defect = kind in NON_DEFECT_KINDS
        kind_counts[kind] += 1

        fields = NON_DEFECT_REQUIRED_FIELDS if non_defect else REQUIRED_FIELDS
        for field in fields:
            if field not in item or item[field] in (None, ''):
                errors.append(f'{tag}: 缺字段 {field}')
        if non_defect and not str(item.get('label_note') or '').strip():
            errors.append(f'{tag}: kind={kind} 缺 label_note（须写明为何不该贴症候）')

        rel = item.get('text_path')
        body_path = (golden_dir / rel) if rel else None
        body = ''
        if body_path is None or not body_path.exists():
            errors.append(f'{tag}: text_path 不存在: {rel}')
        else:
            body = body_path.read_text(encoding='utf-8')
            if not body.strip():
                errors.append(f'{tag}: 正文为空: {rel}')

        sids = item.get('syndrome_ids')
        if not isinstance(sids, list):
            errors.append(f'{tag}: syndrome_ids 不是数组')
            sids = []
        unknown = [s for s in sids if s not in registry]
        if unknown:
            errors.append(f'{tag}: 未收录症候 ID {unknown}（注册表共 {len(registry)} 条）')

        primary = item.get('primary_syndrome_id')
        if sids and primary not in sids:
            errors.append(f'{tag}: primary_syndrome_id={primary} 不在 syndrome_ids={sids}')

        terminal = is_terminal_labeler(item.get('labeler'))
        if terminal:
            term_count['terminal'] += 1
            term_count[f'terminal_{kind}'] = term_count.get(f'terminal_{kind}', 0) + 1

        if non_defect:
            if sids:
                errors.append(
                    f'{tag}: kind={kind} 必须 syndrome_ids=[]（期望不贴症候），实为 {sids}'
                )
            if primary not in (None, ''):
                errors.append(f'{tag}: kind={kind} 不应有 primary_syndrome_id（期望不贴症候）')
            if str(item.get('evidence') or '').strip():
                errors.append(f'{tag}: kind={kind} 不应有 evidence（期望不贴症候）')
        else:
            evidence = item.get('evidence') or ''
            ev_norm = normalize(evidence)
            seg_scope = item.get('evidence_scope') in ('段', '整章')
            if seg_scope:
                bands_scope['段级锚点'] = bands_scope.get('段级锚点', 0) + 1
            if not (5 <= len(ev_norm) <= 20) and not seg_scope:
                errors.append(
                    f'{tag}: evidence 长度 {len(ev_norm)} 不在 5–20 字区间: {evidence!r}'
                )
            elif not seg_scope and body and ev_norm not in normalize(body):
                errors.append(f'{tag}: evidence 不是正文逐字子串: {evidence!r}')

            if terminal:
                if body and ev_norm not in normalize(body):
                    errors.append(
                        f'{tag}: 契约不满足 —— evidence 不是正文逐字子串: {evidence!r}'
                    )
                errors.extend(contract_errors(tag, item, body, ev_norm))

        n = len(normalize(body))
        if n >= 100:
            bands['long_ge100'] += 1
        elif n >= 20:
            bands['short_20_99'] += 1
        else:
            bands['other'] += 1

    meta = {'count': len(items), 'bands': bands, 'registry_size': len(registry),
            'role': role, 'terminal': term_count['terminal'],
            'kinds': kind_counts,
            'terminal_by_kind': {k: term_count[f'terminal_{k}']
                                 for k in ITEM_KINDS if term_count.get(f'terminal_{k}')},
            'scopes': bands_scope}
    return errors, meta


def main() -> int:
    ap = argparse.ArgumentParser(description='金标集纯校验器（不调用模型）')
    ap.add_argument(
        '--golden',
        default='test/golden/diagnosis/v3.json',
        help='金标 JSON 路径（相对仓根；v2 为已冻结的 AI 候选基线，显式传 --golden 才校验）',
    )
    args = ap.parse_args()

    golden_path = (ROOT / args.golden).resolve() if not Path(args.golden).is_absolute() \
        else Path(args.golden)

    errors, meta = validate(golden_path)

    if meta:
        print(f"n 条 = {meta['count']}；注册表症候数 = {meta['registry_size']}；"
              f"role = {meta['role'] or '<未声明>'}；终审条目 = {meta['terminal']}")
        b = meta['bands']
        print(
            f"分布：≥100 字 {b['long_ge100']} 条 / 20–99 字 {b['short_20_99']} 条 "
            f"/ 其他 {b['other']} 条"
        )
        if meta['kinds'].get('defect', 0) != meta['count']:
            tbk = meta['terminal_by_kind']
            print('样本类别：' + ' / '.join(f'{k} {v}' for k, v in meta['kinds'].items())
                  + '；终审：' + ('、'.join(f'{k}×{v}' for k, v in tbk.items()) if tbk else '0'))
        if meta['role'] == 'ai-candidate':
            print('注：role=ai-candidate —— 非金标、永不进一致率分母，只能作候选基线与重标样本。')

    if errors:
        print(f'\n[FAIL] {len(errors)} 条校验不符：')
        for e in errors:
            print('  - ' + e)
        return 1 if meta else 2

    print('[OK] 金标集校验通过：ID 均在册、primary 闭合、evidence 逐字命中、正文非空。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
