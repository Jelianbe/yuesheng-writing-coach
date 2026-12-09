// ─────────────────────────────────────────────────────────────
// 诊断界面配色成对断言（三档 + 三级）
//
// 背景：详情面板与摘要卡曾把三档 / 三级全画成同一个 AppColors.primarySoft，
// 三枚芯片彼此不可辨、暗色主题不翻。本测试锁两件事：
//   · 映射层（diagnosis_style.dart）：三档 / 三级各成一套，暗色取 AppPalette.dark
//   · 渲染层（DiagnosisSummaryCard）：芯片实际取到档位色，零计数档整体降透明
// 一对多错即退化（要么没翻、要么三档同色）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/app_palette.dart';
import 'package:writingcoach/config/diagnosis_style.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/theme/app_theme.dart'
    show buildAppTheme, buildDarkTheme;
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

const _tiers = ['watch', 'keep', 'style'];
const _severities = ['L1', 'L2', 'L3'];

DiagnosisSummaryCardPayload _payload() => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 2,
  watchCount: 1,
  styleCount: 0,
  diagnosisId: 'msg-1',
  observations: const [
    DiagnosisObservationCard(
      dimension: 'pacing_control',
      dimensionName: '节奏控制',
      phenomenon: '节奏偏平',
      readerImpact: '容易让人觉得平淡',
      tier: 'keep',
    ),
  ],
);

Color _colorOf(WidgetTester t, String text) =>
    t.widget<Text>(find.text(text)).style!.color!;

Opacity _opacityOf(WidgetTester t, String text) => t.widget<Opacity>(
  find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first,
);

void main() {
  group('映射层：三档 / 三级语义色是唯一真源', () {
    test('三档在亮色下彼此不同（不再一个 primarySoft 走天下）', () {
      final accents = <Color>{
        for (final tier in _tiers)
          observationTierAccent(AppPalette.light, tier).accent,
      };
      expect(accents.length, 3);
    });

    test('三档在暗色下跟随主题（不得等于亮色值）', () {
      for (final tier in _tiers) {
        expect(
          observationTierAccent(AppPalette.dark, tier).accent,
          isNot(observationTierAccent(AppPalette.light, tier).accent),
          reason: '档位 $tier 暗色未翻 = 裸静态色回归',
        );
      }
    });

    test('L1/L2/L3 三色不同，且取矿物色 token', () {
      expect(
        severityAccent(AppPalette.light, 'L1').accent,
        AppPalette.light.primary,
      );
      expect(
        severityAccent(AppPalette.light, 'L2').accent,
        AppPalette.light.l2Text,
      );
      expect(
        severityAccent(AppPalette.light, 'L3').accent,
        AppPalette.light.l3Text,
      );
      expect(
        {
          for (final s in _severities)
            severityAccent(AppPalette.light, s).accent,
        }.length,
        3,
      );
      for (final s in _severities) {
        expect(
          severityAccent(AppPalette.dark, s).accent,
          isNot(severityAccent(AppPalette.light, s).accent),
          reason: '严重度 $s 暗色未翻',
        );
      }
    });

    test('未知档位 / 未知严重度回退中性，不抛', () {
      expect(
        observationTierAccent(AppPalette.light, 'unknown').accent,
        AppPalette.light.textTertiary,
      );
      expect(
        severityAccent(AppPalette.light, 'L4').accent,
        AppPalette.light.primary,
      );
    });
  });

  group('摘要卡：芯片渲染取档位色（主题成对）', () {
    Future<void> pump(WidgetTester tester, ThemeData theme) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(body: DiagnosisSummaryCard(payload: _payload())),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('亮色：三枚芯片分别取档位色', (tester) async {
      await pump(tester, buildAppTheme());
      expect(_colorOf(tester, '值得保留 2'), AppPalette.light.primary);
      expect(_colorOf(tester, '需要留意 1'), AppPalette.light.l2Text);
      expect(_colorOf(tester, '风格特征 0'), AppPalette.light.textTertiary);
    });

    testWidgets('暗色：同三枚芯片跟主题翻，且不等于亮色', (tester) async {
      await pump(tester, buildDarkTheme());
      expect(_colorOf(tester, '值得保留 2'), AppPalette.dark.primary);
      expect(_colorOf(tester, '需要留意 1'), AppPalette.dark.l2Text);
      expect(_colorOf(tester, '风格特征 0'), AppPalette.dark.textTertiary);
      expect(_colorOf(tester, '值得保留 2'), isNot(AppPalette.light.primary));
      expect(_colorOf(tester, '需要留意 1'), isNot(AppPalette.light.l2Text));
    });

    testWidgets('零计数档整体降透明，有内容的档不降', (tester) async {
      await pump(tester, buildAppTheme());
      expect(_opacityOf(tester, '风格特征 0').opacity, kTierMutedAlpha);
      expect(_opacityOf(tester, '需要留意 1').opacity, 1);
    });
  });
}
