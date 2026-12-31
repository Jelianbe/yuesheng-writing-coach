// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet 分区顺序 / 条件渲染 / 条目字段测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/dimension_labels.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/editor_validator.dart';
import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/services/observation_tier.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/discovery_folded_section.dart';

/// 九维齐全的 payload：每个维度一条观察，用于「首行维度名常显」断言。
/// phenomenon 用与维度 key / 中文名无关的文本，确保断言可区分三层信息。
DiagnosisSummaryCardPayload _nineDimensionPayload() =>
    DiagnosisSummaryCardPayload(
      conclusion: '九维观察',
      keepCount: 0,
      watchCount: kEditorDimensions.length,
      styleCount: 0,
      diagnosisId: 'nine',
      observations: [
        for (var i = 0; i < kEditorDimensions.length; i++)
          DiagnosisObservationCard(
            dimension: kEditorDimensions[i],
            dimensionName: '模型自填 ${i + 1}',
            phenomenon: '模型写下的现象 ${i + 1}',
            evidence: ['证据 ${i + 1}'],
            readerImpact: '影响 ${i + 1}',
            tier: 'watch',
            intentAlignment: 'against',
            visibility: 'pronounced',
          ),
      ],
    );

/// 测试内的九维中文名副本已删除：一律读 `kDimensionLabels`（单一真源）。

DiagnosisSummaryCardPayload _payload({String? advice, String? nextFocus}) =>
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
      nextFocus: nextFocus,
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

    // F6：分组标题拆成「标签 + 横线 + 条数」三段，顺序按标签纵向位置比。
    final watch = tester.getTopLeft(find.text(kTierWatch)).dy;
    final keep = tester.getTopLeft(find.text(kTierKeep)).dy;
    final style = tester.getTopLeft(find.text(kTierStyle)).dy;

    expect(watch, lessThan(keep));
    expect(keep, lessThan(style));
  });

  testWidgets('严重度 pill 只显示中文字样，不带裸 L 档（2026-12-31 真机复验）', (tester) async {
    await _open(tester, _payload());

    expect(find.text('中等'), findsWidgets);
    expect(find.textContaining('L2'), findsNothing);
  });

  testWidgets('建议段 nextFocus 的 P 码不上屏（2026-12-31 真机复验）', (tester) async {
    await _open(tester, _payload(nextFocus: '先处理开头设定倾泻（P002）和黑蛇救场被概括（P017）'));

    expect(find.textContaining('P002'), findsNothing);
    expect(find.textContaining('P017'), findsNothing);
    expect(find.textContaining('先处理开头设定倾泻（'), findsWidgets);
  });

  testWidgets('absent 时剧情层标题与 D1 占位可见，表达层照旧渲染', (tester) async {
    await _open(
      tester,
      const DiagnosisSummaryCardPayload(
        conclusion: '本次未发现显著问题',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        observationStatus: kObservationStatusAbsent,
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

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.byKey(kDetailPlotAbsentKey), findsOneWidget);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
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

  testWidgets('根因 / 本轮小结 已下线：标签与正文均不在面板出现', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      rootCauseAnalysis: '冲突铺垫不足',
      feedbackSummary: '收束平稳',
    );
    await _open(tester, p);

    expect(find.text('根因'), findsNothing);
    expect(find.text('冲突铺垫不足'), findsNothing);
    expect(find.text('本轮小结'), findsNothing);
    expect(find.text('收束平稳'), findsNothing);
  });

  testWidgets('advice 与 nextFocus 均非空：下一步重点 在建议标题之后、advice 正文之前', (
    tester,
  ) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      advice: '先把核心冲突立住。',
      nextFocus: '把人物动机再立住',
    );
    await _open(tester, p);

    final titleDy = tester.getTopLeft(find.text(kAdviceTitle)).dy;
    final focusDy = tester.getTopLeft(find.text('下一步重点：把人物动机再立住')).dy;
    final adviceDy = tester.getTopLeft(find.text('先把核心冲突立住。')).dy;
    expect(titleDy, lessThan(focusDy));
    expect(focusDy, lessThan(adviceDy));
  });

  testWidgets('advice 为 null、nextFocus 非空：建议标题与下一步重点可见，收尾句不渲染', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: '',
      nextFocus: '把人物动机再立住',
    );
    await _open(tester, p);

    expect(find.text(kAdviceTitle), findsOneWidget);
    expect(find.text('下一步重点：把人物动机再立住'), findsOneWidget);
    expect(find.text(kAdviceFooter), findsNothing);
  });

  testWidgets('顶部说明逐字锁定：范围收窄到剧情层/表达层，末句承认建议段性质', (tester) async {
    const expected =
        '下面「剧情层」「表达层」不是评分，也不是读者调查：只写文本里有什么、这样写通常会带来什么效果，判断留给你。末段「教练建议」是方向，不是判决。';
    await _open(tester, _payload());

    expect(find.text(kDetailHeadNote), findsOneWidget);
    expect(kDetailHeadNote, expected);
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

  testWidgets('AC1 必红：默认态首行出固定九维中文名，不出 key 与模型自填名', (tester) async {
    await _open(tester, _nineDimensionPayload());

    for (final dimension in kEditorDimensions) {
      expect(
        find.text(dimension),
        findsNothing,
        reason: '默认态不应出现英文 key: $dimension',
      );
      expect(
        find.text(kDimensionLabels[dimension]!),
        findsOneWidget,
        reason: '默认态首行应出现固定维度名: $dimension',
      );
    }
    for (var i = 0; i < kEditorDimensions.length; i++) {
      expect(
        find.text('模型写下的现象 ${i + 1}'),
        findsOneWidget,
        reason: '默认态应展示模型按文本写的现象',
      );
      expect(
        find.text('模型自填 ${i + 1}'),
        findsNothing,
        reason: '模型自填 dimensionName 不得上屏（只落库）',
      );
    }
    // B：术语折叠按钮随 F1 一并删除
    expect(find.text('术语'), findsNothing, reason: '术语按钮应已删除');
    expect(find.text('收起术语'), findsNothing, reason: '术语按钮应已删除');
  });

  testWidgets('F2：判据标签 pill 上屏（违背意图 / 显著）', (tester) async {
    await _open(tester, _nineDimensionPayload());

    expect(find.text('[违背意图]'), findsNWidgets(kEditorDimensions.length));
    expect(find.text('[显著]'), findsNWidgets(kEditorDimensions.length));
  });
}
