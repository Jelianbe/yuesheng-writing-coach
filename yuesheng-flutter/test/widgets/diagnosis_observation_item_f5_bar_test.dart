// ─────────────────────────────────────────────────────────────
// F5 引文竖线：测**实测尺寸**，不测形状（2026-12-10 真机缺陷回归钉）
//
// 缺陷现场：真机上引文只有缩进和降色，2px 竖线不存在。根因是竖线
// `Container(width: 2)` 没有 height、也没有 child，落在 Column 的无界高度里
// 被测成 0×0。之前那条用例只数了「存在一个 2px 的 Container」，形同没有。
// 这里改成 `tester.getSize` 读真实渲染盒：高度必须 > 0。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/theme/app_theme.dart' show buildAppTheme;
import 'package:writingcoach/widgets/diagnosis_observation_item.dart';

const DiagnosisObservationCard _withEvidence = DiagnosisObservationCard(
  dimension: 'pacing_control',
  dimensionName: '节奏控制',
  phenomenon: '全章 3 处并列罗列都压在开头两段',
  evidence: ['共有三十六条主街、七十二道小巷', '士绅三十七家，商户四百余户'],
  readerImpact: '这一段拿到的信息与「雨夜来客」无关，推进感被拉平',
  tier: 'watch',
  intentAlignment: 'against',
  visibility: 'pronounced',
);

Future<void> _pump(WidgetTester tester, DiagnosisObservationCard item) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: DiagnosisObservationItem(item: item)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('F5 引文竖线实测有尺寸', () {
    testWidgets('竖线宽 2 且高 > 0（高度由引文内容撑开）', (tester) async {
      await _pump(tester, _withEvidence);

      final bar = find.byKey(evidenceBarKey);
      expect(bar, findsOneWidget);

      final size = tester.getSize(bar);
      expect(size.width, 2);
      expect(
        size.height,
        greaterThan(0),
        reason: '高度 0 = 无界高度里塌成 0×0，真机上这条竖线根本画不出来',
      );
      // 两行引文 ⇒ 竖线高度至少覆盖一行正文（低于 8 说明仍没有真正撑开）。
      expect(size.height, greaterThan(8));
    });

    testWidgets('引文为空时不出竖线（不画一根空条）', (tester) async {
      await _pump(
        tester,
        const DiagnosisObservationCard(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '现象句',
          readerImpact: '推进感被拉平',
          tier: 'watch',
        ),
      );
      expect(find.byKey(evidenceBarKey), findsNothing);
    });
  });
}
