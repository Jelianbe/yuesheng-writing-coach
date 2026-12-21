# -*- coding: utf-8 -*-
"""金标契约自测（零模型调用、零花费）——反向验证「降级 / 白名单 / 段级锚点」三道闸真的会红。

依据：2026-12-21 舰长批（DECISIONS §4-653）
------------------------------------------
① `v2.json` 降级为 `role="ai-candidate"` 后，**改个名就进分母**这条路必须被堵；
② 分母只收终审态 `labeler`（白名单：舰长-YYYY-MM-DD / human-… / 编辑-…）；
③ 终审条目的锚点粒度必须与病灶粒度一致：段级病灶（P002 / P004 / P017）不许拿句级锚点交差。

七组用例（全绿 rc=0；任一组不符 rc=1 并点名）
--------------------------------------------
  C1 非终审（ai-unverified）+ P002 + 句级锚点  ⇒ **不报错**（契约只约束终审条目）
  C2 终审（舰长-2026-12-21）+ P002 + 句级锚点 ⇒ **必须报「契约不满足 · 段级病灶」**
  C3 终审 + P002 + 段级锚点（整段原文）      ⇒ **通过**
  C4 终审 + P002 + 缺 evidence_scope         ⇒ **必须报「缺 evidence_scope」**
  C5 labeler="舰长"（无日期）/ "ai-verified"  ⇒ **不算终审态**（不进分母）
  C6 终审 + P001（非段级）+ 句级锚点         ⇒ **通过**（不一刀切）
  C7 role="ai-candidate"                     ⇒ runner 的 role 闸 **不等于 gold**（不发起调用）

用法：python tool/selftest_golden_contract.py
"""
import json
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / 'tool'))

import validate_golden  # noqa: E402
import run_golden_diagnosis as runner  # noqa: E402

BODY = (
    '白天，张芷瑜砸了他的手机，叫他滚出去，还把他钥匙收了。\n\n'
    '全民偶像是一档国内首创的偶像类养成节目，至今已经做到第三季。'
    '前两季是养成男偶像，这一季节目组选择养成女偶像。'
    '原因有二：其一，市场需要；其二，平台要数据。\n\n'
    '他站在门口，没有动。\n'
)

SEG_EVIDENCE = '白天，张芷瑜砸了他的手机'  # 12 字单句
WHOLE_PARAGRAPH = (
    '全民偶像是一档国内首创的偶像类养成节目，至今已经做到第三季。'
    '前两季是养成男偶像，这一季节目组选择养成女偶像。'
    '原因有二：其一，市场需要；其二，平台要数据。'
)


def make_item(labeler: str, sids: list, evidence: str, scope=None) -> dict:
    item = {
        'id': 't01',
        'text_path': 'corpus/t01.txt',
        'syndrome_ids': sids,
        'primary_syndrome_id': sids[0],
        'evidence': evidence,
        'labeler': labeler,
        'labeled_at': '2026-12-21',
    }
    if scope is not None:
        item['evidence_scope'] = scope
    return item


def run_case(items: list, role: str = 'gold') -> list[str]:
    tmp = Path(tempfile.mkdtemp(prefix='golden-negctl-'))
    try:
        (tmp / 'corpus').mkdir(parents=True)
        (tmp / 'corpus' / 't01.txt').write_text(BODY, encoding='utf-8')
        payload = {'version': 'test', 'requires_review': True, 'role': role, 'items': items}
        golden = tmp / 'g.json'
        golden.write_text(json.dumps(payload, ensure_ascii=False), encoding='utf-8')
        errors, _meta = validate_golden.validate(golden)
        return errors
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def has(errors: list[str], *needles: str) -> bool:
    joined = '\n'.join(errors)
    return all(n in joined for n in needles)


def main() -> int:
    fails: list[str] = []
    results: list[str] = []

    def check(name: str, cond: bool, detail: str = '') -> None:
        results.append(f'{name}: {"PASS" if cond else "FAIL"}{(" — " + detail) if detail and not cond else ""}')
        if not cond:
            fails.append(name)

    # C1 非终审 + 段级病灶 + 句级锚点 ⇒ 不报错
    e1 = run_case([make_item('ai-unverified', ['P002'], SEG_EVIDENCE)])
    check('C1 非终审不查契约', e1 == [], f'errors={e1}')

    # C2 终审 + 段级病灶 + 句级锚点 ⇒ 必须报契约不满足
    e2 = run_case([make_item('舰长-2026-12-21', ['P002'], SEG_EVIDENCE, '句')])
    check('C2 终审句级锚点被挡', has(e2, '契约不满足', '段级病灶'), f'errors={e2}')

    # C3 终审 + 段级锚点 ⇒ 通过
    e3 = run_case([make_item('舰长-2026-12-21', ['P002'], WHOLE_PARAGRAPH, '段')])
    check('C3 终审段级锚点通过', e3 == [], f'errors={e3}')

    # C4 终审 + 缺 evidence_scope ⇒ 必须报缺字段
    e4 = run_case([make_item('舰长-2026-12-21', ['P002'], SEG_EVIDENCE)])
    check('C4 终审缺 scope 被挡', has(e4, '缺 evidence_scope'), f'errors={e4}')

    # C5 非终审 labeler 一律不进分母
    rows = [
        {'labeler': '舰长'},
        {'labeler': 'ai-verified'},
        {'labeler': '舰长-2026-12-21'},
        {'labeler': 'human-2026-12-21'},
    ]
    sel = runner.select_scoreable(rows)
    check('C5 白名单只认终审态', len(sel) == 2 and sel[0]['labeler'] == '舰长-2026-12-21',
          f'选中={[x["labeler"] for x in sel]}')
    check('C5b ai-verified 不算终审', not runner.is_terminal_labeler('ai-verified'))
    check('C5c 舰长无日期不算终审', not runner.is_terminal_labeler('舰长'))

    # C6 终审 + 非段级病灶 + 句级锚点 ⇒ 通过（不一刀切）
    e6 = run_case([make_item('舰长-2026-12-21', ['P001'], SEG_EVIDENCE, '句')])
    check('C6 非段级不误伤', e6 == [], f'errors={e6}')

    # C7 role 闸：ai-candidate 必须不等于 gold
    check('C7 role 闸', runner.golden_role({'role': 'ai-candidate'}) != 'gold')
    check('C7b 无 role 也不算 gold', runner.golden_role({}) != 'gold')

    # 回收：全绿的 EXCLUDED 明细
    excl = runner.excluded_breakdown(rows)
    print('排除明细：', excl)

    print('\n'.join(results))
    if fails:
        print(f'\n[FAIL] {len(fails)} 组未通过：{fails}')
        return 1
    print(f'\n[OK] 7 组用例全过（{len(results)} 条断言）')
    return 0


if __name__ == '__main__':
    sys.exit(main())
