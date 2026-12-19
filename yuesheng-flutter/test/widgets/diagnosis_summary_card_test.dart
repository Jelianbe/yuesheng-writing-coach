// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCard 渲染 / 计数行 / 详情入口测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

DiagnosisSummaryCardPayload _payload({
  bool withObservations = true,
  String? reviewNote,
  int failedChunks = 0,
}) => DiagnosisSummaryCardPayload(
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
  reviewNote: reviewNote,
  failedChunks: failedChunks,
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

  testWidgets('空态 + reviewNote：渲染复核备注，不回落「未发现显著问题」', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(
            withObservations: false,
            reviewNote: '本章可判项 6 条，其中 2 条整章复核不成立',
          ),
        ),
      ),
    );

    expect(find.text('本章可判项 6 条，其中 2 条整章复核不成立'), findsOneWidget);
    expect(find.text('本次未发现显著问题'), findsNothing);
  });

  testWidgets('有症候 + 地板备注：floorCopy 文案可见', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(payload: _payload(reviewNote: '本次可判项偏少（2 条）')),
      ),
    );

    expect(find.text('本次可判项偏少（2 条）'), findsOneWidget);
  });

  testWidgets('reviewNote 为 null：不渲染备注文案（不造空行）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.text('本次可判项偏少（2 条）'), findsNothing);
    expect(find.text('本章可判项 6 条，其中 2 条整章复核不成立'), findsNothing);
  });

  testWidgets('failedChunks > 0：渲染部分失败提示条（key + 文案双断言）', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard(payload: _payload(failedChunks: 2))),
    );

    expect(find.byKey(kFailedChunksNoticeKey), findsOneWidget);
    expect(find.text('本轮有 2 段内容未解析成功，诊断结果可能不完整。'), findsOneWidget);
  });

  testWidgets('failedChunks == 0：不渲染部分失败提示条（不造空节点）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.byKey(kFailedChunksNoticeKey), findsNothing);
    expect(find.textContaining('未解析成功'), findsNothing);
  });
}
