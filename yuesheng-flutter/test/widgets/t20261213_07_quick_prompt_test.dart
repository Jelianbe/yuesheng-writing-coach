// ─────────────────────────────────────────────────────────────
// T-20261213-07 D 方案 v2 — 首屏建议卡区与目录不变量测试
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/features/chat/chat_welcome.dart';
import 'package:writingcoach/features/chat/quick_prompt_catalog.dart';

void main() {
  Widget buildWelcome({ValueChanged<String>? onQuickPrompt}) {
    return MaterialApp(
      home: Scaffold(body: ChatWelcome(onQuickPrompt: onQuickPrompt)),
    );
  }

  group('目录不变量', () {
    test('D2 覆盖 N0–N4 各至少一条，去重阶段数 = 5', () {
      final stages = kQuickPromptCatalog.map((p) => p.stage).toSet();
      expect(stages, {
        QuickPromptStage.n0,
        QuickPromptStage.n1,
        QuickPromptStage.n2,
        QuickPromptStage.n3,
        QuickPromptStage.n4,
      });
      expect(stages.length, 5);
      expect(kQuickPromptCatalog.length, 12);
      expect(kQuickPromptCatalog.map((p) => p.id).toSet().length, 12);
    });

    test('类一全部含 N0 四簇原词；类二不含任一 N0 原词', () {
      for (final p in kStarterQuickPrompts) {
        expect(
          kBeginnerTriggerPhrases.any((phrase) => p.text.contains(phrase)),
          isTrue,
          reason: '${p.id} 必须保留 N0 四簇原词',
        );
      }
      for (final p in kTechniqueQuickPrompts) {
        expect(
          kBeginnerTriggerPhrases.any((phrase) => p.text.contains(phrase)),
          isFalse,
          reason: '${p.id} 不得含 N0 原词，免得误进零基础',
        );
      }
      expect(kStarterQuickPrompts.map((p) => p.category).toSet(), {
        QuickPromptCategory.starter,
      });
      expect(kTechniqueQuickPrompts.map((p) => p.category).toSet(), {
        QuickPromptCategory.technique,
      });
    });

    test('首屏 4 卡：上排 2 条 N0 + 下排 2 条技法（世界/人物）', () {
      expect(kFeaturedQuickPrompts.map((p) => p.id).toList(), [
        'starter-never',
        'starter-stuck',
        'tech-world',
        'tech-character',
      ]);
      expect(
        kFeaturedQuickPrompts
            .take(2)
            .every((p) => p.category == QuickPromptCategory.starter),
        isTrue,
      );
      expect(
        kFeaturedQuickPrompts
            .skip(2)
            .every((p) => p.category == QuickPromptCategory.technique),
        isTrue,
      );
    });
  });

  group('ChatWelcome 建议区', () {
    testWidgets('传 onQuickPrompt：渲染标题 + 4 张首屏卡 + 全部建议入口', (tester) async {
      await tester.pumpWidget(buildWelcome(onQuickPrompt: (_) {}));
      expect(find.text(kQuickPromptHeader), findsOneWidget);
      expect(find.text('$kQuickPromptAllEntry ›'), findsOneWidget);
      for (final p in kFeaturedQuickPrompts) {
        expect(find.byKey(ValueKey('quick_prompt_${p.id}')), findsOneWidget);
        expect(find.text(p.text), findsOneWidget);
      }
    });

    testWidgets('未传 onQuickPrompt：整个建议区不渲染（默认兼容）', (tester) async {
      await tester.pumpWidget(buildWelcome());
      expect(find.text(kQuickPromptHeader), findsNothing);
      expect(find.text('$kQuickPromptAllEntry ›'), findsNothing);
      expect(
        find.byKey(const ValueKey('quick_prompt_starter-never')),
        findsNothing,
      );
    });

    testWidgets('点首屏卡：回调收到对应文案', (tester) async {
      String? sent;
      await tester.pumpWidget(buildWelcome(onQuickPrompt: (t) => sent = t));
      await tester.tap(find.byKey(const ValueKey('quick_prompt_tech-world')));
      expect(sent, '我不会构建世界观');
      await tester.tap(
        find.byKey(const ValueKey('quick_prompt_starter-never')),
      );
      expect(sent, '我从来没写过，怎么开始？');
    });

    testWidgets('点全部建议：底部抽屉展示 12 条 + 两分区，点选回调并关闭', (tester) async {
      String? sent;
      await tester.pumpWidget(buildWelcome(onQuickPrompt: (t) => sent = t));

      await tester.tap(find.byKey(const ValueKey('quick_prompt_all')));
      await tester.pumpAndSettle();

      expect(find.text(kQuickPromptSheetTitle), findsOneWidget);
      expect(find.text(kStarterSectionTitle), findsOneWidget);
      expect(find.text(kTechniqueSectionTitle), findsOneWidget);
      for (final p in kQuickPromptCatalog) {
        expect(
          find.byKey(ValueKey('quick_prompt_sheet_${p.id}')),
          findsOneWidget,
        );
      }

      final target = find.byKey(
        const ValueKey('quick_prompt_sheet_tech-self-check'),
      );
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();

      expect(sent, '写完怎么自己检查');
      expect(
        find.byKey(const ValueKey('quick_prompt_sheet_tech-self-check')),
        findsNothing,
      );
    });
  });
}
