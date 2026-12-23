// ─────────────────────────────────────────────────────────────
// D′ 共现裁决门禁断言（T-20261221-05 第 2 批 · 报批稿 v2 §4.2 / §4.4）
//
// AC-D1 文本面：分块链与短链首轮块同读单一真源裁决块（逐字节同文）；
//        active 8 行在位；pending_sample（D5/D8）不进注入面；R-009 门控。
// AC-D2 执行面：主从对同现且证据 Jaccard ≥ 0.5 ⇒ 只留主条、从条进
//        report.adjudicated、证据并集；证据不达阈值不裁（防误砍）；
//        互斥对一律不硬裁；纯函数不改输入。
//
// 注意：本批无真机 / 真模型证据；AC-D3（44 索引样本回放 · 人类判词一致率）
// 属真层，本文件不覆盖，回执如实登记为「不能证」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_prompt.dart';
import 'package:writingcoach/services/cooccurrence_adjudication_data.dart';
import 'package:writingcoach/services/merge_convergence.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
import 'package:writingcoach/types/teaching_types.dart';

Syndrome _s(String id, Severity severity, List<String> evidence) => Syndrome(
  syndromeId: id,
  name: 'n-$id',
  severity: severity,
  evidence: evidence,
  explanation: 'x-$id',
);

/// active 裁决对编号（pending_sample 的 D5/D8 不在列）。
const List<String> kActivePairIds = [
  'D1',
  'D2',
  'D3',
  'D4',
  'D6',
  'D7',
  'D9',
  'D10',
];

void main() {
  group('AC-D1 文本面：双馈同文 + pending_sample 不注入', () {
    test('分块链与短链首轮块都含同一裁决块（逐字节同文）', () {
      final block = buildCooccurrenceAdjudicationBlock();
      expect(block, isNotEmpty, reason: 'active 规则不应为空');

      final chunk = buildChunkSystemPrompt();
      expect(chunk.contains(block), isTrue, reason: '分块链未注入裁决块');

      final firstRound = buildFirstRoundCriteriaBlock();
      expect(firstRound.contains(block), isTrue, reason: '短链首轮块未注入裁决块');
    });

    test('active 8 行在位；D5/D8（pending_sample）不进注入面', () {
      final block = buildCooccurrenceAdjudicationBlock();
      for (final pid in kActivePairIds) {
        expect(block.contains('- $pid '), isTrue, reason: '缺 $pid 裁决行');
      }
      expect(block.contains('- D5 '), isFalse, reason: 'D5 待样本行被注入');
      expect(block.contains('- D8 '), isFalse, reason: 'D8 待样本行被注入');
    });

    test('R-009 门控：涉及被关症候的裁决行剔除', () {
      final disabled = {'P004'};
      final block = buildCooccurrenceAdjudicationBlock(disabled: disabled);
      // D1 = P002·P004、D4 = P021·P004 ⇒ 随 P004 一并剔除；
      // 其余不涉及 P004 的 active 行仍在。
      expect(block.contains('- D1 '), isFalse, reason: '被关 P004 的 D1 行未剔除');
      expect(block.contains('- D4 '), isFalse, reason: '被关 P004 的 D4 行未剔除');
      expect(block.contains('- D6 '), isTrue, reason: '未涉及被关症候的 D6 行被误剔');
    });
  });

  group('AC-D2 执行面：主从硬兜底（阈值 0.5，互斥不裁）', () {
    test('正例：主从对证据重叠 ≥ 0.5 ⇒ 只留主条，从条进 adjudicated，证据并集', () {
      // D1 = P002(主) · P004(从)：{aaa,bbb} ∩ {aaa,bbb,ccc} = 2/3 ≥ 0.5
      final result = mergeOutputConvergence([
        _s('P002', Severity.l2, ['aaa', 'bbb']),
        _s('P004', Severity.l2, ['aaa', 'bbb', 'ccc']),
      ]);
      expect(result.displayed.map((s) => s.syndromeId).toList(), ['P002']);
      expect(result.report.adjudicated, ['P004']);
      expect(result.displayed.single.evidence.toSet(), {
        'aaa',
        'bbb',
        'ccc',
      }, reason: '并集证据被丢');
    });

    test('负例：证据不相交（Jaccard=0）⇒ 两条各出各的，不硬裁', () {
      final result = mergeOutputConvergence([
        _s('P002', Severity.l2, ['aaa']),
        _s('P004', Severity.l2, ['bbb']),
      ]);
      expect(result.displayed.map((s) => s.syndromeId).toSet(), {
        'P002',
        'P004',
      });
      expect(result.report.adjudicated, isEmpty);
    });

    test('互斥对（D5 P006·P021）证据全重叠也不硬裁', () {
      final result = mergeOutputConvergence([
        _s('P006', Severity.l2, ['x', 'y']),
        _s('P021', Severity.l2, ['x', 'y']),
      ]);
      expect(result.displayed.map((s) => s.syndromeId).toSet(), {
        'P006',
        'P021',
      });
      expect(result.report.adjudicated, isEmpty);
    });

    test('D10 = P011(主) · P006(从)：重叠达阈值 ⇒ 裁 P006', () {
      final result = mergeOutputConvergence([
        _s('P011', Severity.l1, ['钩子', '悬念']),
        _s('P006', Severity.l2, ['钩子', '悬念', '堆砌']),
      ]);
      expect(result.displayed.map((s) => s.syndromeId).toList(), ['P011']);
      expect(result.report.adjudicated, ['P006']);
    });

    test('纯函数：输入列表不被修改', () {
      final input = [
        _s('P002', Severity.l2, ['aaa', 'bbb']),
        _s('P004', Severity.l2, ['aaa', 'bbb', 'ccc']),
      ];
      final adjudicatedOut = adjudicateCooccurrence(input);
      expect(input.length, 2);
      expect(adjudicatedOut.adjudicated, ['P004']);
      expect(adjudicatedOut.syndromes.map((s) => s.syndromeId).toList(), [
        'P002',
      ]);
    });
  });
}
