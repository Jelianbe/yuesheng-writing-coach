// ─────────────────────────────────────────────────────────────
// 隐私与费用告知对话框：widget 测试（v0.1 发布准备批任务 2）
//
// 覆盖路径：
//   #1 未确认 → maybeShowPrivacyNoticeOnce 弹出 → 三段文案可见
//   #2 点「我知道了」→ 关闭 + flag 落库（'1'）
//   #3 已确认（flag='1'）→ 不再弹出
//   #4 直接 showPrivacyNoticeDialog（设置页语义）→ 关闭但不写 flag
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/router/app_router.dart';
import 'package:writingcoach/widgets/privacy_notice_dialog.dart';
import 'package:writingcoach/widgets/privacy_notice_page.dart';

void main() {
  late AppDatabase db;
  late AppStateRepository appState;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appState = AppStateRepository(db);
  });

  tearDown(() async => db.close());

  Widget buildHost(Future<void> Function(BuildContext) onTap) {
    return MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: ElevatedButton(
            onPressed: () => onTap(ctx),
            child: const Text('trigger'),
          ),
        ),
      ),
    );
  }

  testWidgets('#1 未确认 → 弹出 + 三段文案可见', (tester) async {
    await tester.pumpWidget(
      buildHost(
        (ctx) => maybeShowPrivacyNoticeOnce(ctx, appState, isWeb: false),
      ),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsOneWidget);
    expect(find.textContaining('发送至你所选的 AI 服务商 API'), findsOneWidget);
    expect(find.textContaining('匿名上报诊断涉及的症候类别与次数'), findsOneWidget);
    expect(find.textContaining('服务商账户按用量承担'), findsOneWidget);
  });

  testWidgets('#2 点「我知道了」→ 关闭 + flag 落库', (tester) async {
    await tester.pumpWidget(
      buildHost(
        (ctx) => maybeShowPrivacyNoticeOnce(ctx, appState, isWeb: false),
      ),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsNothing);
    expect(await appState.getValue(kPrivacyNoticeAckKey), '1');
  });

  testWidgets('#3 已确认 → 不再弹出', (tester) async {
    await appState.setValue(kPrivacyNoticeAckKey, '1');

    await tester.pumpWidget(
      buildHost(
        (ctx) => maybeShowPrivacyNoticeOnce(ctx, appState, isWeb: false),
      ),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsNothing);
  });

  testWidgets('#4 设置页直开语义 → 关闭后不写 flag', (tester) async {
    await tester.pumpWidget(
      buildHost((ctx) => showPrivacyNoticeDialog(ctx, isWeb: false)),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsOneWidget);
    await tester.tap(find.text('我知道了'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsNothing);
    // flag 的写入只属于首启一次性路径（maybeShowPrivacyNoticeOnce）
    expect(await appState.getValue(kPrivacyNoticeAckKey), isNull);
  });

  test('#5 rootNavigatorKey 已挂到 appRouter（main 层轮播结束的告知借它取 context）', () {
    // 防接线回归：若 router 丢失 navigatorKey 配置，main._maybeShowPrivacyNotice
    // 永远取不到 context，轮播路径的告知会静默失效（无编译错误、无日志）。
    expect(
      identical(appRouter.configuration.navigatorKey, rootNavigatorKey),
      isTrue,
    );
  });

  // ── 2026-11-11 按平台分支（`§4-500`）──────────────────────────────
  // 判据设计：web 与非 web **互为负对照**。
  //   只断言 web 三句 → 分不清「分支写对了」与「整串被换掉了」；
  //   只断言非 web 三句 → 同上。
  //   故两侧各一条，且 web 侧额外断言「**不得**出现服务商措辞」
  //   （若哪天有人把两分支合并回一套话，这条会红）。

  test('#6 web 分支：免费体验通道 + 本机保存 + 费用 + 统计 + 反馈，不得出现服务商措辞', () {
    final lines = privacyNoticeLines(isWeb: true);
    expect(lines.length, 5);
    // A1 版 B 第 1 句：通道可用才发送，不可用不发送（分档告知，不单向承诺发送）
    expect(lines[0], contains('免费体验通道'));
    expect(lines[0], contains('发送给平台 AI 服务'));
    expect(lines[0], contains('通道不可用时不发送'));
    expect(lines[1], contains('浏览器本地'));
    expect(lines[2], contains('不向你收取 API 费用'));
    expect(lines[2], contains('填入自己的 API Key'));
    expect(lines[3], contains('匿名上报少量使用统计'));
    expect(lines[3], contains('文本指纹'));
    expect(lines[4], contains('反馈群 470562649'));
    // 负向：web 用户没有服务商 ⇒ 出现这句就是虚假告知
    final joined = lines.join('\n');
    expect(joined, isNot(contains('你所选的 AI 服务商')));
    expect(joined, isNot(contains('服务商账户')));
    // 负向（判据①后半句的机器承载）：通道不可用分支的文案不得承诺「会发送」——
    // 首句必须写明「不可用时不发送」，且整段不得出现把发送说成必然的措辞。
    expect(lines[0], contains('通道不可用时不发送'));
    for (final overclaim in ['始终发送', '一定会发送', '必定发送', '一定发送', '必定会发送']) {
      expect(
        joined,
        isNot(contains(overclaim)),
        reason: 'web 告知把发送说成必然：$overclaim',
      );
    }
  });

  test('#7 非 web 正对照：发送第三方 / 本机留存 / 不代收费用 / 统计 / 反馈', () {
    expect(privacyNoticeLines(isWeb: false), const [
      '· 你的作品文本会发送至你所选的 AI 服务商 API，用于生成诊断与教学反馈；除本次诊断所需文本外，不读取你的其他个人信息。',
      '· 所有稿件与练习记录都保存在本机设备上，应用不上传、也不在服务器保存你的作品原文。',
      '· API 调用费用由你对应的服务商账户按用量承担，本应用不代收任何费用。',
      '· 为改进教学，应用会匿名上报诊断涉及的症候类别与次数（不含稿件原文、文本长度或任何可识别你身份的信息）。',
      '· 反馈：遇到问题或有建议，可加入反馈群 470562649。',
    ]);
  });

  test('#9 R-027 隐私诚实化：两分支都不得含「无任何遥测」虚假陈述', () {
    // 成对负对照：只测一侧会漏另一分支旧句残留。
    for (final isWeb in [true, false]) {
      final joined = privacyNoticeLines(isWeb: isWeb).join('\n');
      expect(
        joined,
        isNot(contains('无任何遥测')),
        reason: 'isWeb=$isWeb 分支仍含与出网埋点冲突的虚假陈述',
      );
      expect(joined, contains('匿名上报'));
      expect(joined, contains('不含稿件原文'));
    }
  });

  testWidgets('#8 web 弹窗实际渲染：出现免费体验通道、不出现服务商账户', (tester) async {
    await tester.pumpWidget(
      buildHost((ctx) => showPrivacyNoticeDialog(ctx, isWeb: true)),
    );
    await tester.tap(find.text('trigger'));
    await tester.pumpAndSettle();

    expect(find.text('开始之前，请了解'), findsOneWidget);
    expect(find.textContaining('免费体验通道'), findsOneWidget);
    expect(find.textContaining('浏览器本地'), findsOneWidget);
    expect(find.textContaining('服务商账户'), findsNothing);
    expect(find.textContaining('发送至你所选的'), findsNothing);
  });

  testWidgets('#10 隐私页渲染：标题 + 四要点 + 反馈群可见', (tester) async {
    await tester.pumpWidget(MaterialApp(home: PrivacyNoticePage(isWeb: false)));
    await tester.pumpAndSettle();

    expect(find.text('隐私与费用说明'), findsOneWidget);
    expect(find.textContaining('本机设备'), findsOneWidget);
    expect(find.textContaining('不代收任何费用'), findsOneWidget);
    expect(find.textContaining('反馈群 470562649'), findsOneWidget);
  });
}
