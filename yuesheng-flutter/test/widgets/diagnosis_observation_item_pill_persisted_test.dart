// ─────────────────────────────────────────────────────────────
// 面板级：落库 → 重建 → pill 真的上屏（2026-12-10 真机 F2 缺陷回归钉）
//
// 与 `diagnosis_detail_sheet_style_test.dart` 里那条「构造出来的卡片能渲染
// pill」不同：那条跳过了**落库这一趟**，所以 toJson 漏键时它照样绿、真机上
// 整栏空白。这里走的是产品真实链路：
//   内存态 Payload → payload.toJson()（= messages.content 写入内容）
//   → jsonDecode → DiagnosisSummaryCardPayload.fromJson（= 重开会话读回）
//   → DiagnosisObservationItem → 屏幕上必须出现两枚 pill。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/theme/app_theme.dart' show buildAppTheme;
import 'package:writingcoach/widgets/diagnosis_observation_item.dart';

/// 内存态 payload（模型这一轮报出来的样子：判据两字段齐）。
DiagnosisSummaryCardPayload _inMemoryPayload() =>
    const DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 1,
      styleCount: 0,
      diagnosisId: 'msg-pill',
      observations: [
        DiagnosisObservationCard(
          dimension: 'pacing_control',
          dimensionName: '人物纵深',
          phenomenon: '全章 3 处并列罗列都压在开头两段',
          evidence: ['共有三十六条主街、七十二道小巷'],
          readerImpact: '这一段拿到的信息与「雨夜来客」无关，推进感被拉平',
          tier: 'watch',
          intentAlignment: 'against',
          visibility: 'pronounced',
        ),
      ],
    );

Future<void> _pumpItem(
  WidgetTester tester,
  DiagnosisObservationCard item,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: DiagnosisObservationItem(item: item)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('落库往返后面板仍出判据 pill', () {
    testWidgets('内存态 → toJson → 读回 → 条目上屏两枚 pill', (tester) async {
      // 1) 落库：产品写 messages.content 走的就是 payload.toJson() + jsonEncode。
      final stored = jsonEncode(_inMemoryPayload().toJson());
      // 2) 重开会话：读回。
      final reloaded = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(stored) as Map<String, dynamic>,
      );
      expect(reloaded.observations, hasLength(1));

      await _pumpItem(tester, reloaded.observations.first);

      expect(
        find.text('[违背意图]'),
        findsOneWidget,
        reason: '落库丢了 intent_alignment ⇒ 重开后 pill 消失（2026-12-10 真机现象）',
      );
      expect(find.text('[显著]'), findsOneWidget);
    });

    testWidgets('内存态直接上屏与往返后上屏一致（两枚 pill 同在）', (tester) async {
      await _pumpItem(tester, _inMemoryPayload().observations.first);
      expect(find.text('[违背意图]'), findsOneWidget);
      expect(find.text('[显著]'), findsOneWidget);
    });

    testWidgets('模型没给判据字段时一枚 pill 都不出（不造假）', (tester) async {
      final reloaded = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(_inMemoryPayload().toJson()))
            as Map<String, dynamic>,
      );
      final stripped = DiagnosisObservationCard(
        dimension: reloaded.observations.first.dimension,
        dimensionName: reloaded.observations.first.dimensionName,
        phenomenon: reloaded.observations.first.phenomenon,
        readerImpact: reloaded.observations.first.readerImpact,
        tier: reloaded.observations.first.tier,
      );
      await _pumpItem(tester, stripped);
      expect(find.textContaining('['), findsNothing);
    });
  });
}
