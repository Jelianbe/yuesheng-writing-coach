// 摘要卡结论句：没读到正文时不得下任何判词（2026-12-28 真机导出回归）。
//
// 现场：`会话记录-新建会话-2026-12-28.json` —— chapterChars=0、
// observationIssue=no_source、syndromes=[]，结论却是「本次未发现显著问题」。

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
import 'package:writingcoach/services/diagnosis_summary_conclusion.dart';

void main() {
  group('summaryConclusion', () {
    final noSource = kDiagnosisNoSourceNotice(
      NoSourceReason.chapterBodyUnavailable,
    );

    test('零正文 + no_source：不给「未发现显著问题」，复用来源闸同一句', () {
      expect(
        summaryConclusion(
          verdict: null,
          feedbackSummary: null,
          syndromeCount: 0,
          chapterChars: 0,
          observationIssue: 'no_source',
        ),
        noSource,
      );
    });

    test('零正文 + no_source：模型 verdict 也不采信（没读到，判词就是编的）', () {
      expect(
        summaryConclusion(
          verdict: '整体节奏稳健，未见明显问题',
          feedbackSummary: '这一章读着挺顺',
          syndromeCount: 0,
          chapterChars: 0,
          observationIssue: 'no_source',
        ),
        noSource,
      );
    });

    test('有正文 + 零症候：仍走「本次未发现显著问题」（既有口径不回退）', () {
      expect(
        summaryConclusion(
          verdict: null,
          feedbackSummary: null,
          syndromeCount: 0,
          chapterChars: 8200,
          observationIssue: null,
        ),
        '本次未发现显著问题',
      );
    });

    test('有正文但观察层 no_marker：不改结论（观察失败 ≠ 没读到）', () {
      expect(
        summaryConclusion(
          verdict: null,
          feedbackSummary: null,
          syndromeCount: 0,
          chapterChars: 8200,
          observationIssue: 'no_marker',
        ),
        '本次未发现显著问题',
      );
    });

    test('verdict 优先于 feedbackSummary，非零症候兜底带条数', () {
      expect(
        summaryConclusion(
          verdict: '前三章人物动机立得住',
          feedbackSummary: '小结',
          syndromeCount: 3,
          chapterChars: 8200,
          observationIssue: null,
        ),
        '前三章人物动机立得住',
      );
      expect(
        summaryConclusion(
          verdict: '   ',
          feedbackSummary: null,
          syndromeCount: 3,
          chapterChars: 8200,
          observationIssue: null,
        ),
        '本轮发现 3 处可留意之处',
      );
    });
  });
}
