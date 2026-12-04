// ─────────────────────────────────────────────────────────────
// focus_card_test — 焦点卡单点跳转（T-20261204-07 a 案）
//
// 覆盖：
//   1. 卡体存在可点击外壳（InkWell）
//   2. 点击 → push `/syndrome-learner-detail/<focusId>`，extra 带原 note
//   3. 症候 ID 不在资料注册表内 → 不跳转、不崩（静默降级）
//
// a 案硬约束：零新增用户可见文案。本文件只断言「通路」，不断言任何新文案
// （若将来加「开始练」类文案，那属 b 案 ⇒ 先触 R-027，再改本文件）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:writingcoach/features/growth/focus_card.dart';
import 'package:writingcoach/services/focus_card_builder.dart';
import 'package:writingcoach/services/syndrome_learner_notes.dart';
import 'package:writingcoach/services/syndrome_skill_levels.dart';

/// 测试夹具：只填渲染必需字段，不做教学计算。
FocusCardData _cardData(String focusId) => FocusCardData(
  focusId: focusId,
  focusName: '焦点症候名',
  focusScore: 3.2,
  reason: '测试用 reason',
  skillLevel: SkillLevel.l2,
  intervention: InterventionLevel.weDo,
  stagnated: false,
  progressNarrative: '测试用坐标叙事',
);

/// 最小路由宿主：'/'(卡片) + 详情页标记（用于判定是否真的跳转）。
/// `onDetail` 用于把 `state.extra` 取出来核对。
GoRouter _router(FocusCardData data, {void Function(Object?)? onDetail}) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => Scaffold(body: FocusCard(data: data)),
      ),
      GoRoute(
        path: '/syndrome-learner-detail/:id',
        builder: (_, state) {
          onDetail?.call(state.extra);
          return const Scaffold(body: Text('DETAIL_PAGE_MARKER'));
        },
      ),
    ],
  );
}

/// 点卡体。必须点 InkWell 自身：`FocusCard` 外层是 `mainAxisSize.max` 的
/// Column（填满宿主高度），点它的中心会落到卡片下方的空白，tap 静默打空。
Future<void> _tapCardBody(WidgetTester tester) async {
  await tester.tap(
    find.descendant(of: find.byType(FocusCard), matching: find.byType(InkWell)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('#1 卡体存在可点击外壳（InkWell 在 FocusCard 内）', (tester) async {
    final router = _router(_cardData('P004'));
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(FocusCard),
        matching: find.byType(InkWell),
      ),
      findsOneWidget,
      reason: '焦点卡是纯展示 → 学员看到症候名却点不动（T-20261204-07 缺陷本体）',
    );
  });

  testWidgets('#2 点击卡体 → 跳 /syndrome-learner-detail/<focusId>，extra 带原 note', (
    tester,
  ) async {
    Object? capturedExtra;
    final router = _router(
      _cardData('P004'),
      onDetail: (extra) => capturedExtra = extra,
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await _tapCardBody(tester);

    // ★ 不能用 currentConfiguration.uri 判 push：go_router 的 ImperativeRouteMatch
    //   不改 uri（仓内同款结论见 t25_a_transition_parity_probe_test.dart:448）。
    //   判据二件套 = 目标页真出现 + 路由栈深度 +1（1 根 → 2）。
    expect(
      find.text('DETAIL_PAGE_MARKER'),
      findsOneWidget,
      reason: '点击未接通路（目标页没出现）',
    );
    expect(
      router.routerDelegate.currentConfiguration.matches.length,
      2,
      reason: 'push 未入栈：仍停在根路由',
    );
    expect(
      router.routerDelegate.currentConfiguration.matches.last.matchedLocation,
      '/syndrome-learner-detail/P004',
      reason: '入栈路径与 focusId 不一致',
    );
    expect(capturedExtra, isA<SyndromeLearnerNote>());
    expect((capturedExtra! as SyndromeLearnerNote).id, 'P004');
  });

  testWidgets('#3 注册表外 focusId → 点击不跳转、不崩（静默降级）', (tester) async {
    final router = _router(_cardData('P999'));
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await _tapCardBody(tester);

    expect(tester.takeException(), isNull, reason: '注册表外 id 不许抛异常');
    expect(
      router.routerDelegate.currentConfiguration.matches.length,
      1,
      reason: '注册表外 id 不许入栈（跳空页）',
    );
    expect(find.text('DETAIL_PAGE_MARKER'), findsNothing);
  });
}
