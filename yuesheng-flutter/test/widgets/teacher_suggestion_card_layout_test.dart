// 建议卡内容完整性判据（T-20261206-02）：卡面被压扁 / 丢元素 / 按钮被裁 三类退化均可红。
// 本文件只测布局完整性，不改生产行为；触控尺寸 Material 48 规范缺口另挂 T-20261206-03，不在此卡修。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/widgets/teacher_suggestion_card.dart';

const _syndromeName = '情绪标签化';
const _decisionFallback = '引导练习'; // guide 兜底文案（targetSyndromeName 为空时才渲染）

TeacherSuggestionCardPayload _payload() => TeacherSuggestionCardPayload(
  suggestionId: 'layout-probe-1',
  teachingDecision: 'guide',
  naturalLanguage: '情绪标签化让读者出戏，试着改成动作与细节。',
  taskType: 'rewrite',
  taskDescription: '找出章节中 3 处情绪标签化表达，改写成动作与感官细节。',
  difficulty: 'medium',
  evaluationCriteria: const ['避免直接使用情绪词'],
  targetSyndromeId: 'P001',
  targetSyndromeName: _syndromeName,
  source: 'diagnosis',
);

Widget _host(Widget child) => ProviderScope(
  child: MaterialApp(
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

Future<void> _pumpCard(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(TeacherSuggestionCard(payload: _payload())));
  await tester.pumpAndSettle();
}

Finder get _filled => find.byType(FilledButton);
Finder get _outlined => find.byType(OutlinedButton);
Finder get _more => find.byType(PopupMenuButton<String>);
Finder get _card => find.byType(TeacherSuggestionCard);

void main() {
  testWidgets('AC1 症候名真名渲染：文本非空且等于注入名，未兜底成 decision 文案', (tester) async {
    await _pumpCard(tester);

    expect(find.text(_syndromeName), findsOneWidget, reason: '症候名文本未渲染');
    final rendered = tester.widget<Text>(find.text(_syndromeName)).data ?? '';

    expect(rendered.trim(), isNotEmpty, reason: '症候名文本为空串或占位');
    expect(
      rendered,
      equals(_syndromeName),
      reason: '渲染文本不等于注入的 targetSyndromeName（疑似兜底成 decision 类型）',
    );
    expect(rendered, isNot(equals(_decisionFallback)));
    expect(
      find.text(_decisionFallback),
      findsNothing,
      reason: '真名存在时不应兜底渲染 decision 文案',
    );
  });

  testWidgets('AC2 可点区合同：三按钮高 ≥34，两个 Expanded 宽 ≥200，更多宽 ≥44', (tester) async {
    await _pumpCard(tester);

    final filled = tester.getSize(_filled);
    final outlined = tester.getSize(_outlined);
    final more = tester.getSize(_more);

    expect(filled.height, greaterThanOrEqualTo(34.0), reason: '开始练习高度被压');
    expect(outlined.height, greaterThanOrEqualTo(34.0), reason: '跳过此建议高度被压');
    expect(more.height, greaterThanOrEqualTo(34.0), reason: '更多高度被压');
    expect(filled.width, greaterThanOrEqualTo(200.0), reason: '开始练习宽度被裁');
    expect(outlined.width, greaterThanOrEqualTo(200.0), reason: '跳过此建议宽度被裁');
    expect(more.width, greaterThanOrEqualTo(44.0), reason: '更多宽度被裁');
  });

  testWidgets('AC3 高度不被压：卡片高 ≥ 子项高之和（含垂直 padding 与间距），无渲染异常', (tester) async {
    await _pumpCard(tester);

    // 检出力备注：实测变异①（卡片垂直 padding 归零，卡片 134→110）与变异②（按钮行套
    // SizedBox(height:32)，卡片 134→132）均无 RenderFlex overflow / 渲染库异常，本条数值判据
    // 对这两种退化检出力接近零；真正拦住变异的是 AC2 高度阈值（变异②）与 AC4 留白（变异①）。
    // takeException == null 仅作辅助条件保留。
    final header = find
        .ancestor(of: find.text(_syndromeName), matching: find.byType(Row))
        .first;
    final actionRow = find
        .ancestor(of: _filled, matching: find.byType(Row))
        .first;
    final description = find.textContaining('3 处情绪标签化');

    final hHeader = tester.getSize(header).height;
    final hAction = tester.getSize(actionRow).height;
    final hDesc = tester.getSize(description).height;
    const gap = 10.0; // 头部/描述/按钮行之间两处 SizedBox(height: 10)
    const verticalPadding = 24.0; // AppSpacing.md(12) × 2 上下内边距
    final expected = hHeader + hDesc + hAction + gap * 2 + verticalPadding;

    expect(
      tester.takeException(),
      isNull,
      reason:
          '出现 RenderFlex overflowed 或 EXCEPTION CAUGHT BY RENDERING LIBRARY',
    );
    expect(
      tester.getSize(_card).height,
      greaterThanOrEqualTo(expected - 0.5),
      reason: '卡片高度被压到子项所需高度之和以下',
    );
  });

  testWidgets('AC4 按钮不越界：三按钮完整落在卡片内，四边留白 ≥8px', (tester) async {
    await _pumpCard(tester);

    final cardRect = tester.getRect(_card);
    final cases = <String, Finder>{
      '开始练习': _filled,
      '跳过此建议': _outlined,
      '更多': _more,
    };

    cases.forEach((label, finder) {
      final r = tester.getRect(finder);
      expect(cardRect.contains(r.topLeft), isTrue, reason: '$label 左上角越出卡片');
      expect(
        cardRect.contains(r.bottomRight),
        isTrue,
        reason: '$label 右下角越出卡片',
      );
      expect(
        r.left - cardRect.left,
        greaterThanOrEqualTo(8.0),
        reason: '$label 左侧留白 <8px',
      );
      expect(
        cardRect.right - r.right,
        greaterThanOrEqualTo(8.0),
        reason: '$label 右侧留白 <8px',
      );
      expect(
        r.top - cardRect.top,
        greaterThanOrEqualTo(8.0),
        reason: '$label 顶部留白 <8px',
      );
      expect(
        cardRect.bottom - r.bottom,
        greaterThanOrEqualTo(8.0),
        reason: '$label 底部留白 <8px',
      );
    });
  });
}
