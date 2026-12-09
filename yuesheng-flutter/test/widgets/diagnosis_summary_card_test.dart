// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCard 渲染 / 计数行 / 详情入口测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

DiagnosisSummaryCardPayload _payload({bool withObservations = true}) =>
    DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 2,
      watchCount: 1,
      styleCount: 3,
      diagnosisId: 'msg-1',
      observations: withObservations
          ? [
              DiagnosisObservationCard(
                dimension: 'pacing_control',
                dimensionName: '节奏控制',
                phenomenon: '节奏偏平',
                evidence: const ['前半段推进较慢'],
                readerImpact: '容易让人觉得平淡',
                tier: 'keep',
              ),
              DiagnosisObservationCard(
                dimension: 'conflict_dynamics',
                dimensionName: '冲突动态',
                phenomenon: '冲突偏弱',
                evidence: const ['对抗不够明确'],
                readerImpact: '紧张感不足',
                tier: 'watch',
              ),
            ]
          : const [],
      syndromes: const [],
      advice: null,
    );

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('渲染结论句', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));
    expect(find.text('基本完整'), findsOneWidget);
  });

  testWidgets('有观察时渲染三档计数（值得保留 / 需要留意 / 风格特征）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.text('值得保留 2'), findsOneWidget);
    expect(find.text('需要留意 1'), findsOneWidget);
    expect(find.text('风格特征 3'), findsOneWidget);
  });

  testWidgets('无观察时不渲染计数行', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard(payload: _payload(withObservations: false))),
    );

    expect(find.text('值得保留 2'), findsNothing);
    expect(find.text('需要留意 1'), findsNothing);
    expect(find.text('风格特征 3'), findsNothing);
  });

  testWidgets('点「查看详情」打开详情面板', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    await tester.tap(find.text(kSummaryEntry));
    await tester.pumpAndSettle();

    expect(find.text('诊断详情'), findsOneWidget);
  });

  testWidgets('点档位计数 chip 打开详情面板', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    await tester.tap(find.text('需要留意 1'));
    await tester.pumpAndSettle();

    expect(find.text('诊断详情'), findsOneWidget);
  });

  testWidgets('解析失败兜底空卡：不崩溃、不渲染结论', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard.fromMessageContent('not-a-json')),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('基本完整'), findsNothing);
  });
}
