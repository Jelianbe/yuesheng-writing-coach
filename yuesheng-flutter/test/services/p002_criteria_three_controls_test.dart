// ─────────────────────────────────────────────────────────────
// p002_criteria_three_controls_test — P002 判据三组结构性负控
//
// ★ 验证层级声明（2026-12-21 批）：
// 本测试只验证判据文本的组成（结构性）——锚点例句、限定语、裁决问句是否
// 在场；不验证模型在真实输入上的判定（行为性）。行为验需要真机 + 真模型，
// 本批未批模型调用：不起 8899 代理、不写 outputs/llm_usage.jsonl。
//
// ★ 2026-12-21 S1 装置清理：B03/X23 对话倾泻锚点已从判据体移出至
//   test/fixtures/p002_carrier_anchor_moved.md（判据体内嵌样本逐字句 = 循环
//   证明，故移出）。负控 3 由「判据体锚点在场」改为「归档在场 + 判据体不得
//   回嵌」；缺席方向另由 tool/check_criteria_no_embedded_sample.py 兜底。
//
// 三组负控：
//   1. 老铁匠 ❌ 未命中锚点仍在，且带「单条设定 + 场景在推进」限定语；
//   2. B17 好评样本（一缕残魂）不得被写成倾泻锚点；④⑤ 裁决问句在场；
//   3. B03/X23 对话倾泻 ✅ 锚点归档在 fixture，判据体不得回嵌逐字句。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';

void main() {
  final p002 = getSyndromeCriteriaSections(const ['P002']);
  final archive = File(
    'test/fixtures/p002_carrier_anchor_moved.md',
  ).readAsStringSync();

  setUpAll(() {
    expect(p002.isNotEmpty, true, reason: 'P002 段应可从 KB 提取');
  });

  group('负控 1 · 老铁匠 ❌ 未命中锚点保留 + 限定语在场', () {
    test('老铁匠例原文（这是百炼钢）仍在 ❌ 未命中锚点中', () {
      expect(p002, contains('老铁匠把刀放在灯下看了看'));
      expect(p002, contains('这是百炼钢'));
    });

    test('未命中前提限定：单条设定 + 场景在推进', () {
      expect(p002, contains('单条设定 + 场景在推进'));
    });
  });

  group('负控 2 · B17 好评样本不入倾泻锚点 + ④⑤ 裁决问句在场', () {
    test('B17 好评样本「一缕残魂」不得出现在 P002 判据/锚点中', () {
      expect(p002, isNot(contains('一缕残魂')));
    });

    test('④ 复述判定问句原文在场', () {
      expect(p002, contains('该设定在本片段之前是否已经出现过？'));
    });

    test('⑤ 场景推进判定问句原文在场', () {
      expect(p002, contains('交代这段时，场景是否在推进？'));
    });
  });

  group('负控 3 · B03/X23 对话倾泻锚点归档在场 + 判据体不得回嵌', () {
    test('归档 fixture 含对话锚点首句逐字句', () {
      expect(archive, contains('是这样的，这个世界呢比较特别，这里面的人跟野兽差别不大'));
    });

    test('归档理由含「成块」「停摆」病灶判定词', () {
      final anchorBlock = archive.substring(archive.indexOf('是这样的，这个世界呢比较特别'));
      expect(anchorBlock, contains('成块'));
      expect(anchorBlock, contains('停摆'));
    });

    test('判据体不得回嵌该逐字句（缺席方向）', () {
      expect(p002, isNot(contains('是这样的，这个世界呢比较特别，这里面的人跟野兽差别不大')));
    });
  });
}
