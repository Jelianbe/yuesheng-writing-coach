// 批 D · 学员可见文案净化（范围卡 / 跨章提示 / 观察校验提示）
//
// 目的：学员屏幕上不得出现内部编号（P0xx/A0xx/T0xx）、裸严重度码（L1/L2/L3）、
// 以及工程自证腔（逐字命中 / 判词 / 找不到原句 / 引文校验）。
// 正向臂同时断言中文症候名、原文引文、章号、中文严重度在屏 —— 防「删行假绿」。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/range_diagnosis_progress.dart';
import 'package:writingcoach/services/range_diagnosis_summary.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/widgets/diagnosis_cross_chapter_notice.dart';
import 'package:writingcoach/widgets/diagnosis_plot_dropped_notice.dart';
import 'package:writingcoach/widgets/diagnosis_range_card.dart';

final _internalId = RegExp(r'[PAT]\d{3}');
final _bareLevel = RegExp(r'(^|[^A-Za-z])L[123]($|[^A-Za-z])');
const _jargon = ['逐字命中', '找不到原句', '引文校验', '判词', '症候'];

void _expectNoEngineeringWords(WidgetTester tester) {
  final texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .toList();
  final joined = texts.join('\n');
  expect(_internalId.hasMatch(joined), isFalse, reason: '内部编号泄漏：$joined');
  expect(_bareLevel.hasMatch(joined), isFalse, reason: '裸严重度码泄漏：$joined');
  for (final w in _jargon) {
    expect(joined.contains(w), isFalse, reason: '工程黑话「$w」在屏：$joined');
  }
}

void main() {
  testWidgets('范围卡：P017/L2 只呈现中文名+中文严重度+章号+引文，无内部码/黑话', (tester) async {
    final run = DiagnosisRun(
      sessionId: 's1',
      manuscriptId: 'ms1',
      chapterIds: const ['c1', 'c2', 'c3'],
      fromNo: 1,
      toNo: 3,
      doneChapterIds: const ['c1', 'c2'],
    );
    final summary = RangeDiagnosisSummary(
      manuscriptId: 'ms1',
      diagnosedChapters: 2,
      totalChapters: 3,
      rows: const [
        RangeSyndromeRow(
          syndromeId: 'P017',
          name: '跳跃叙事/过度概括',
          severity: Severity.l2,
          chapterOrders: [2],
          firstEvidence: '三年后他成了城里最好的剑客',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiagnosisRangeCard(
            progress: RangeDiagnosisProgress(run: run, summary: summary),
            expandAll: true,
          ),
        ),
      ),
    );

    // 正向：学员该看到的都在
    expect(find.text('跳跃叙事/过度概括'), findsOneWidget);
    expect(find.text('中等'), findsOneWidget);
    expect(find.text('第 2 章'), findsWidgets);
    expect(find.textContaining('三年后他成了城里最好的剑客'), findsOneWidget);
    // 负向：不该看到的一律不在
    _expectNoEngineeringWords(tester);
  });

  test('跨章提示：用中文症候名，不直出编号、不写自证脚注', () {
    final ledger = buildCrossChapterLedger(const [
      ChapterDiagnosisRun(
        chapterId: 'c1',
        chapterOrder: 1,
        syndromeIds: {'P017'},
        timestamp: 0,
      ),
      ChapterDiagnosisRun(
        chapterId: 'c2',
        chapterOrder: 2,
        syndromeIds: {'P017'},
        timestamp: 0,
      ),
      ChapterDiagnosisRun(
        chapterId: 'c3',
        chapterOrder: 3,
        syndromeIds: {'P017'},
        timestamp: 0,
      ),
    ]);
    final text = crossChapterNoticeOf(ledger)!;
    expect(text, contains('跳跃叙事/过度概括'));
    expect(_internalId.hasMatch(text), isFalse);
    expect(text, isNot(contains('逐字命中')));
    expect(text, isNot(contains('当轮判词')));
  });

  test('观察被挡提示：不写「引文/原句/逐字」工程闸门术语', () {
    const payload = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 1,
      diagnosisId: 'msg-1',
      unbackedObservationCount: 2,
      rejectedObservationCount: 1,
    );
    final text = droppedObservationNoticeOf(payload)!;
    expect(text, contains('2'));
    expect(text, contains('1'));
    expect(text, isNot(contains('引文')));
    expect(text, isNot(contains('原句')));
    expect(text, isNot(contains('逐字')));
  });
}
