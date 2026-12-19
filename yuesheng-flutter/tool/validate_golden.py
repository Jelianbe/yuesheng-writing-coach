# -*- coding: utf-8 -*-
"""金标集纯校验器（零模型调用、零花费）。

依据（T-20261219-07 AC-1）
------------------------
每条金标条目必须满足：
  ① text_path 指向的正文文件存在且非空；
  ② syndrome_ids 全部 ∈ 注册表现行 ID（真源 lib/services/syndrome_registry.dart
     及其 part 分片 syndrome_registry_records_p1..p4.dart，不从脚本里猜 ID）；
  ③ primary_syndrome_id ∈ syndrome_ids；
  ④ evidence 是该条正文的**逐字子串**，长度（去空白）5–20 字；
  ⑤ id / labeler / labeled_at 字段齐全。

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
REGISTRY_PARTS = [
    ROOT / 'lib' / 'services' / f'syndrome_registry_records_p{i}.dart'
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

    for idx, item in enumerate(items):
        tag = f'#{idx} {item.get("id", "<无 id>")}'
        if not isinstance(item, dict):
            errors.append(f'{tag}: 条目不是对象')
            continue

        for field in REQUIRED_FIELDS:
            if field not in item or item[field] in (None, ''):
                errors.append(f'{tag}: 缺字段 {field}')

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

        evidence = item.get('evidence') or ''
        ev_norm = normalize(evidence)
        if not (5 <= len(ev_norm) <= 20):
            errors.append(
                f'{tag}: evidence 长度 {len(ev_norm)} 不在 5–20 字区间: {evidence!r}'
            )
        elif body and ev_norm not in normalize(body):
            errors.append(f'{tag}: evidence 不是正文逐字子串: {evidence!r}')

        n = len(normalize(body))
        if n >= 100:
            bands['long_ge100'] += 1
        elif n >= 20:
            bands['short_20_99'] += 1
        else:
            bands['other'] += 1

    meta = {'count': len(items), 'bands': bands, 'registry_size': len(registry)}
    return errors, meta


def main() -> int:
    ap = argparse.ArgumentParser(description='金标集纯校验器（不调用模型）')
    ap.add_argument(
        '--golden',
        default='test/golden/diagnosis/v2.json',
        help='金标 JSON 路径（相对仓根）',
    )
    args = ap.parse_args()

    golden_path = (ROOT / args.golden).resolve() if not Path(args.golden).is_absolute() \
        else Path(args.golden)

    errors, meta = validate(golden_path)

    if meta:
        print(f"n 条 = {meta['count']}；注册表症候数 = {meta['registry_size']}")
        b = meta['bands']
        print(
            f"分布：≥100 字 {b['long_ge100']} 条 / 20–99 字 {b['short_20_99']} 条 "
            f"/ 其他 {b['other']} 条"
        )

    if errors:
        print(f'\n[FAIL] {len(errors)} 条校验不符：')
        for e in errors:
            print('  - ' + e)
        return 1 if meta else 2

    print('[OK] 金标集校验通过：ID 均在册、primary 闭合、evidence 逐字命中、正文非空。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
