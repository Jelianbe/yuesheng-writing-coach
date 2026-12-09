// ─────────────────────────────────────────────────────────────
// 详情面板「一条颜色一个语义」+ 共用条目骨架 + 术语热区 + 弹层挂根 Navigator
//
// 四条都是 2026-12-08 真机实测查出来的（T-20261208-09…-12），此前单测全绿
// 但真机不合格：配色各自为政、两段条目骨架不同、术语热区 12px、弹层被压进
// 分支 Navigator 罩不住底部 Tab。每条都写成可回退的红灯断言。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/app_palette.dart';
import 'package:writingcoach/config/diagnosis_style.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show DiagnosisSyndromeCard;
import 'package:writingcoach/theme/app_theme.dart' show buildAppTheme;
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/diagnosis_observation_item.dart';
import 'package:writingcoach/widgets/yue_sheet.dart';

DiagnosisSummaryCardPayload _payload() => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 0,
  watchCount: 1,
  styleCount: 1,
  diagnosisId: 'msg-1',
  observations: const [
    DiagnosisObservationCard(
      dimension: 'pacing_control',
      dimensionName: '节奏控制',
      phenomenon: '开篇第二段用并列句罗列城史',
      readerImpact: '推进感被拉平',
      tier: 'watch',
    ),
    DiagnosisObservationCard(
      dimension: 'dialogue_dynamics',
      dimensionName: '对话动力学',
      phenomenon: '对话每句独立成段',
      readerImpact: '张力落在段间距上',
      tier: 'style',
    ),
  ],
  syndromes: const [
    DiagnosisSyndromeCard(
      syndromeId: 'P002',
      name: '信息倾泻',
      severity: 'L2',
      evidenceCount: 1,
      evidence: ['共有三十六条主街'],
      readerImpact: '读者记不住',
    ),
  ],
  nextFocus: 'P002 信息倾泻',
);

/// 收集所有「带左侧边框」的容器装饰，用于比对两段条目骨架。
List<Border> _leftBorders(WidgetTester t) => t
    .widgetList<Container>(find.byType(Container))
    .map((c) => c.decoration)
    .whereType<BoxDecoration>()
    .map((d) => d.border)
    .whereType<Border>()
    .where((b) => b.left.width > 0)
    .toList();

Future<void> _pumpSheet(WidgetTester tester, ThemeData theme) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDiagnosisDetailSheet(
              context,
              payload: _payload(),
              focusTier: 'watch',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  group('T-20261208-12：分区条只承担"分区"，不承担颜色语义', () {
    test('分区条不落在任何档位/严重度色上（不撞色）', () {
      for (final p in [AppPalette.light, AppPalette.dark]) {
        final semantic = <Color>{
          for (final tier in ['watch', 'keep', 'style'])
            observationTierAccent(p, tier).accent,
          for (final s in ['L1', 'L2', 'L3']) severityAccent(p, s).accent,
        };
        expect(
          semantic,
          isNot(contains(sectionBarColor(p))),
          reason: '分区条与某个档位色撞色 = 同一屏两套颜色语义',
        );
      }
    });

    test('分区条随主题翻（不得是裸静态色）', () {
      expect(
        sectionBarColor(AppPalette.light),
        isNot(sectionBarColor(AppPalette.dark)),
      );
    });

    testWidgets('渲染层：剧情层与表达层标题色条逐点同值', (tester) async {
      await _pumpSheet(tester, buildAppTheme());
      final bars = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => c.constraints?.minWidth == 3)
          .map((c) => (c.decoration as BoxDecoration?)?.color)
          .whereType<Color>()
          .toSet();
      expect(bars.length, 1, reason: '两段分区条颜色不一致');
      expect(bars.single, AppPalette.light.textInk);
    });
  });

  group('T-20261208-11：两层条目共用骨架', () {
    testWidgets('剧情层观察条目与表达层症候条目的左色条参数一致', (tester) async {
      await _pumpSheet(tester, buildAppTheme());
      // 观察条目 2 条 + 症候 1 条 = 3 条 2px 左色条，宽度/透明度全等。
      final entryBars = _leftBorders(
        tester,
      ).where((b) => b.left.width == kEntryBarWidth).toList();
      expect(entryBars.length, greaterThanOrEqualTo(3));
      expect(entryBars.map((b) => b.left.color.a).toSet().length, 1);
      expect(entryBars.first.left.color.a, closeTo(kEntryBarAlpha, 1e-6));
    });

    testWidgets('条目内容相对色条统一内缩 kEntryBarInset', (tester) async {
      await _pumpSheet(tester, buildAppTheme());
      final item = tester.widget<DiagnosisObservationItem>(
        find.byType(DiagnosisObservationItem).first,
      );
      expect(item.item.tier, 'watch');
      // 观察条目内的 Container 带 8 的左内边距。
      final padded = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) => (c.padding as EdgeInsets?)?.left == kEntryBarInset)
          .toList();
      expect(padded, isNotEmpty);
    });
  });

  group('T-20261208-09：术语开关可见且热区 ≥48dp', () {
    testWidgets('下划线取可见色（不再是分隔线级 border）', (tester) async {
      await _pumpSheet(tester, buildAppTheme());
      final toggle = tester.widget<Text>(find.text('术语').first);
      expect(toggle.style!.decoration, TextDecoration.underline);
      expect(toggle.style!.decorationColor, AppPalette.light.textTertiary);
      expect(
        toggle.style!.decorationColor,
        isNot(AppPalette.light.border),
        reason: '下划线取 border = 落在 paper 底上不可见',
      );
    });

    testWidgets('热区 ≥48×48dp', (tester) async {
      await _pumpSheet(tester, buildAppTheme());
      final size = tester.getSize(
        find.byKey(dimensionTermToggleKey('pacing_control')),
      );
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  });

  group('T-20261208-13：判据标签上屏（[违背意图] / [显著]）', () {
    test('DTO 透传模型原生字段（intent_alignment / observation_visibility）', () {
      final card = DiagnosisObservationCard.fromJson(const {
        'dimension': 'pacing_control',
        'dimension_name': '节奏控制',
        'phenomenon': '并列句罗列城史',
        'reader_impact': '推进感被拉平',
        'tier': 'watch',
        'intent_alignment': 'against',
        'observation_visibility': 'pronounced',
      });
      expect(card.intentAlignment, 'against');
      expect(card.visibility, 'pronounced');
    });

    testWidgets('违背意图 + 显著 ⇒ 两枚标签都在；都缺失 ⇒ 一枚都不出', (tester) async {
      Future<void> pump(DiagnosisObservationCard item) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(body: DiagnosisObservationItem(item: item)),
          ),
        );
        await tester.pumpAndSettle();
      }

      await pump(
        const DiagnosisObservationCard(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '并列句罗列城史',
          readerImpact: '推进感被拉平',
          tier: 'watch',
          intentAlignment: 'against',
          visibility: 'pronounced',
        ),
      );
      expect(find.text('[违背意图]'), findsOneWidget);
      expect(find.text('[显著]'), findsOneWidget);

      await pump(
        const DiagnosisObservationCard(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '并列句罗列城史',
          readerImpact: '推进感被拉平',
          tier: 'style',
        ),
      );
      expect(find.textContaining('['), findsNothing);
    });
  });

  group('T-20261208-10：弹层挂根 Navigator（遮罩罩得住底部 Tab）', () {
    testWidgets('从分支 Navigator 打开时，路由压在根栈上', (tester) async {
      final innerKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: innerKey,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (context) => Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showYueModalBottomSheet<void>(
                      context: context,
                      builder: (_) =>
                          const SizedBox(height: 120, child: Text('sheet')),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('sheet'), findsOneWidget);
      expect(
        innerKey.currentState!.canPop(),
        isFalse,
        reason: '弹层被压进分支 Navigator = 罩不住底部 Tab',
      );
    });
  });
}
