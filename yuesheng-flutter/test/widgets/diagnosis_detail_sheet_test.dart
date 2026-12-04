// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet 分区顺序 / 条件渲染 / 条目字段测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/discovery_folded_section.dart';

DiagnosisSummaryCardPayload _payload({String? advice}) =>
    DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 1,
      watchCount: 1,
      styleCount: 1,
      diagnosisId: 'msg-1',
      observations: const [
        DiagnosisObservationCard(
          dimension: 'conflict_dynamics',
          dimensionName: '冲突动态',
          phenomenon: '冲突偏弱',
          evidence: ['对抗不够明确'],
          readerImpact: '紧张感不足',
          tier: 'watch',
        ),
        DiagnosisObservationCard(
          dimension: 'dialogue_dynamics',
          dimensionName: '对话动态',
          phenomenon: '对话贴合人物',
          evidence: ['台词符合身份'],
          readerImpact: '人物更立体',
          tier: 'keep',
        ),
        DiagnosisObservationCard(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '句式偏短',
          evidence: ['短句连续出现'],
          readerImpact: '读感轻快',
          tier: 'style',
        ),
      ],
      syndromes: const [
        DiagnosisSyndromeCard(
          syndromeId: 'P001',
          name: '概述代替呈现',
          severity: 'L2',
          evidenceCount: 1,
          evidence: ['这段直接交代结论'],
          readerImpact: '读者没有被说服的过程',
        ),
      ],
      advice: advice,
    );

Widget _sheetHost(DiagnosisSummaryCardPayload payload) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => showDiagnosisDetailSheet(context, payload: payload),
        child: const Text('open'),
      ),
    ),
  ),
);

Future<void> _open(
  WidgetTester tester,
  DiagnosisSummaryCardPayload payload,
) async {
  await tester.pumpWidget(_sheetHost(payload));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('分区顺序：剧情层 在 表达层 之前', (tester) async {
    await _open(tester, _payload());

    final plot = tester.getTopLeft(find.text(kLayerPlot)).dy;
    final expr = tester.getTopLeft(find.text(kLayerExpr)).dy;
    expect(plot, lessThan(expr));
  });

  testWidgets('剧情层三档顺序：需要留意 → 值得保留 → 风格特征', (tester) async {
    await _open(tester, _payload());

    final watch = tester.getTopLeft(find.text('需要留意 1')).dy;
    final keep = tester.getTopLeft(find.text('值得保留 1')).dy;
    final style = tester.getTopLeft(find.text('风格特征 1')).dy;

    expect(watch, lessThan(keep));
    expect(keep, lessThan(style));
  });

  testWidgets('无观察数据时剧情层分区不渲染', (tester) async {
    await _open(
      tester,
      const DiagnosisSummaryCardPayload(
        conclusion: '本次未发现显著问题',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        syndromes: [
          DiagnosisSyndromeCard(
            syndromeId: 'P001',
            name: '概述代替呈现',
            severity: 'L2',
            evidenceCount: 1,
            evidence: ['这段直接交代结论'],
          ),
        ],
      ),
    );

    expect(find.text(kLayerPlot), findsNothing);
    expect(find.text(kLayerExpr), findsOneWidget);
  });

  testWidgets('advice 为 null 时建议段整体不渲染', (tester) async {
    await _open(tester, _payload());

    expect(find.text(kAdviceTitle), findsNothing);
    expect(find.text(kAdviceFooter), findsNothing);
  });

  testWidgets('advice 非空时渲染建议标题与收尾句', (tester) async {
    await _open(tester, _payload(advice: '先把核心冲突立住。'));

    expect(find.text(kAdviceTitle), findsOneWidget);
    expect(find.text('先把核心冲突立住。'), findsOneWidget);
    expect(find.text(kAdviceFooter), findsOneWidget);
  });

  testWidgets('观察条目渲染现象 / 原文证据 / 预计效果；症候条目同理', (tester) async {
    await _open(tester, _payload());

    // 剧情层观察条目
    expect(find.text('冲突偏弱'), findsOneWidget);
    expect(find.text('“对抗不够明确”'), findsOneWidget);
    expect(find.text('预计效果：紧张感不足'), findsOneWidget);

    // 表达层症候条目
    expect(find.text('概述代替呈现'), findsOneWidget);
    expect(find.text('“这段直接交代结论”'), findsOneWidget);
    expect(find.text('预计效果：读者没有被说服的过程'), findsOneWidget);
  });

  testWidgets('有章节名 → 标题「章节名 · 诊断详情」', (tester) async {
    final titled = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      chapterTitle: '第三章',
    );
    await _open(tester, titled);
    expect(find.text('第三章 · 诊断详情'), findsOneWidget);
    expect(find.text('诊断详情'), findsNothing);
  });

  testWidgets('无章节名 → 标题回退「诊断详情」', (tester) async {
    final plain = DiagnosisSummaryCardPayload(
      conclusion: '本次未发现显著问题',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
    );
    await _open(tester, plain);
    expect(find.text('诊断详情'), findsOneWidget);
  });

  testWidgets('根因 / 本轮小结 / 下一步重点 复用既有标签渲染为纯文本段', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      rootCauseAnalysis: '冲突铺垫不足',
      feedbackSummary: '收束平稳',
      nextFocus: '把人物动机再立住',
    );
    await _open(tester, p);

    expect(find.text('根因'), findsOneWidget);
    expect(find.text('冲突铺垫不足'), findsOneWidget);
    expect(find.text('本轮小结'), findsOneWidget);
    expect(find.text('收束平稳'), findsOneWidget);
    expect(find.text('下一步重点：把人物动机再立住'), findsOneWidget);
  });

  testWidgets('discovery 非空时接回既有折叠条', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      discovery: const DiscoverySectionCard(configured: true, unclassified: []),
    );
    await _open(tester, p);
    expect(find.byType(DiscoveryFoldedSection), findsOneWidget);
  });

  testWidgets('discovery 为 null 时不渲染折叠条', (tester) async {
    final plain = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
    );
    await _open(tester, plain);
    expect(find.byType(DiscoveryFoldedSection), findsNothing);
  });
}
