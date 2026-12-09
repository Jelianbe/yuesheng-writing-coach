// ─────────────────────────────────────────────────────────────
// api_config_nudge 测试 — 使用 AI 功能时的「配置 API」引导（C2）
//
// 为什么必须有本文件（批次 1f4abb61 的真实教训）：
//   该批次把 maybeShowApiConfigNudge 接进了三个发送/诊断入口，但**没跑全量测试**
//   （ADR 自述「沙箱跳过全量，CI 兜底」）⇒ 由于本 helper 会读
//   LlmConfigStorage（flutter_secure_storage），而 testWidgets 下**未 mock 的该
//   平台通道会永久挂起**（同一坑见 test/helpers/mock_last_session_storage.dart 批次50），
//   导致 24 例既有测试全部卡死在入口、断言连锁转红。
//   ⇒ 本文件把「引导自身行为」钉住，把「通道隔离」显式化，避免同类事故复发。
//
// ★ 2026-12-04 口径变更（T-20261204-15 · 舰长裁「甲案 + 删」）：
//   触发策略由「一次性」改为「**每次**」；一次性闸门（api_config_hint_seen）
//   已摘，本 helper 不再读也不再写该 key。原 #4「已看过 ⇒ 不弹 + 不触碰 secure
//   storage」是**旧行为判据**，本批按新口径改写（不是为了让红变绿）：
//   - 旧：已看过 ⇒ 不弹（短路在配置读取之前）
//   - 新：已看过 ⇒ **仍弹**，且必然读配置（`reads` 非空成为正对照）
//
// 覆盖：
//   #1 未配 → 弹，且**不写** api_config_hint_seen（证明无副作用）
//   #2 〔稍后〕→ 关闭对话框，不导航
//   #3 〔去设置〕→ 关闭对话框 + 深链 /settings
//   #4 已看过（seen=true）→ **仍然弹**（频次＝每次）★ 旧判据已改口径
//   #5 已配（账号 + key 齐全）→ 不弹
//   #6 连续两次触发 → **两次都弹**（AC2）
//   #7 弹窗正文不得再出现「会走免费测试模式」半句（AC3）
//   #8 守卫谓词 isFreeModeDeadEnd 四象限（AC1-③：只判 cfg 必错）
//   #9 仅旧单键、无 ai_accounts 行 → 不弹（T-20261208-04；旧判据只认账号表必红）
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/features/onboarding/api_config_nudge.dart';
import 'package:writingcoach/router/app_routes.dart';
import 'package:writingcoach/services/llm_config_storage.dart';
import 'package:writingcoach/services/platform_quota_channel.dart';

import '../helpers/mock_secure_storage.dart';

/// 假平台通道（只为谓词单测：证明「有通道 ⇒ 不算死路」）
class _FakeChannel implements PlatformQuotaChannel {
  @override
  bool get isAvailable => true;

  @override
  Future<PlatformQuotaResult> chat({
    required List<PlatformQuotaMessage> messages,
    required void Function(String delta) onDelta,
    bool Function()? isCancelled,
    int? maxTokens,
  }) async => const PlatformQuotaResult(content: '垫付真诊断', finishReason: 'stop');
}

void main() {
  late AppDatabase db;
  late MockSecureStorage storage;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    storage = MockSecureStorage()..install();
  });

  tearDown(() async {
    storage.uninstall();
    await db.close();
  });

  /// 触发按钮（helper 需要真实 BuildContext，故经按钮回调触发）
  Widget triggerButton() => Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () async => maybeShowApiConfigNudge(context, db),
        child: const Text('触发'),
      ),
    ),
  );

  Future<void> trigger(WidgetTester tester) async {
    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();
  }

  testWidgets('#1 未配 → 弹，且不写 api_config_hint_seen（无副作用）', (tester) async {
    await tester.pumpWidget(MaterialApp(home: triggerButton()));

    await trigger(tester);

    expect(find.text('还未配置 AI 服务商 API'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);
    // 新口径：不再「先落 seen 再弹」——本 helper 对该 key 零写入
    expect(
      await AppStateRepository(db).getApiConfigHintSeen(),
      isFalse,
      reason: 'T-20261204-15 后本 helper 不得再写 api_config_hint_seen',
    );
  });

  testWidgets('#2 〔稍后〕→ 关闭对话框，不导航', (tester) async {
    await tester.pumpWidget(MaterialApp(home: triggerButton()));
    await trigger(tester);

    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(find.text('还未配置 AI 服务商 API'), findsNothing);
    expect(find.text('触发'), findsOneWidget);
  });

  testWidgets('#3 〔去设置〕→ 关闭对话框 + 深链 /settings', (tester) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => triggerButton()),
        GoRoute(
          path: AppRoutes.settings,
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text('SETTINGS_STUB'))),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await trigger(tester);

    await tester.tap(find.text('去设置'));
    await tester.pumpAndSettle();

    expect(find.text('还未配置 AI 服务商 API'), findsNothing);
    expect(find.text('SETTINGS_STUB'), findsOneWidget);
  });

  testWidgets('#4 已看过（seen=true）→ 仍然弹（频次＝每次）★ 旧判据改口径', (tester) async {
    await AppStateRepository(db).setApiConfigHintSeen(true);

    await tester.pumpWidget(MaterialApp(home: triggerButton()));
    await trigger(tester);

    // ★ 核心判据（本批改口径的唯一落点）：flag 不再是闸门
    expect(
      find.text('还未配置 AI 服务商 API'),
      findsOneWidget,
      reason: '一次性闸门已摘：已看过也必须弹（T-20261204-15 舰长裁「每次」）',
    );
    // 反面对照：flag 没有被本 helper 来回翻转（新口径对它零写入、零读取）
    expect(
      await AppStateRepository(db).getApiConfigHintSeen(),
      isTrue,
      reason: 'flag 保持 true 而弹窗照弹 ⇒ 证明它确实不再是闸门',
    );
  });

  testWidgets('#5 已配（账号 + key 齐全）→ 不弹', (tester) async {
    await AIAccountRepository(db).createAccount(
      name: 'deepseek',
      baseUrl: 'https://api.deepseek.com',
      model: 'deepseek-v4-flash',
      apiKey: 'sk-test-key',
    );

    await tester.pumpWidget(MaterialApp(home: triggerButton()));
    await trigger(tester);

    expect(find.text('还未配置 AI 服务商 API'), findsNothing);
    expect(storage.reads, contains('yuesheng_ai_account_keys'));
  });

  testWidgets('#6 连续两次触发 → 两次都弹（AC2）', (tester) async {
    await tester.pumpWidget(MaterialApp(home: triggerButton()));

    await trigger(tester);
    expect(find.text('还未配置 AI 服务商 API'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    expect(find.text('还未配置 AI 服务商 API'), findsNothing);

    await trigger(tester);
    expect(
      find.text('还未配置 AI 服务商 API'),
      findsOneWidget,
      reason: '频次＝每次：第二次触发仍须弹（把一次性闸门加回 ⇒ 本例必红）',
    );
  });

  testWidgets('#7 弹窗正文不得再出现「会走免费测试模式」半句（AC3）', (tester) async {
    await tester.pumpWidget(MaterialApp(home: triggerButton()));
    await trigger(tester);

    expect(find.text('还未配置 AI 服务商 API'), findsOneWidget);
    // 精确串（逐字，含标点）：删掉的那半句
    expect(
      find.text('当前会走「免费测试模式」（离线示例），结果仅供体验。'),
      findsNothing,
      reason: '弹窗不得再承诺「会走免费测试模式」——它在替假成功辩护',
    );
    // 反面对照：模糊匹配也不得命中
    expect(
      find.textContaining('免费测试模式'),
      findsNothing,
      reason: '弹窗树内任何位置都不该出现该串',
    );
  });

  testWidgets('#9 仅旧单键、无 ai_accounts 行 → 不弹（T-20261208-04 旧判据必红）', (
    tester,
  ) async {
    // 只预置旧三键，不建任何账号行：解析器旧键回退 ⇒ 已配置。
    // 旧判据只认账号表（getDefaultAccountConfig() != null）⇒ 会误判未配置而弹窗。
    storage.seedConfigured();

    await tester.pumpWidget(MaterialApp(home: triggerButton()));
    await trigger(tester);

    expect(
      find.text('还未配置 AI 服务商 API'),
      findsNothing,
      reason: '旧单键回退构成可用配置；入口判定走 isLlmConfigured 单源，不应弹',
    );
  });

  test('AC1-③ 守卫谓词：只判 cfg 是错的，必须同时判平台通道', () {
    const cfg = LlmConfigValues(
      apiKey: 'sk-test',
      baseUrl: 'https://api.example.com',
      model: 'm',
    );
    final channel = _FakeChannel();

    // 四象限
    expect(
      isFreeModeDeadEnd(cfg: cfg, platform: null),
      isFalse,
      reason: '有 key ⇒ 非死路',
    );
    expect(
      isFreeModeDeadEnd(cfg: cfg, platform: channel),
      isFalse,
      reason: '有 key + 有通道 ⇒ 非死路',
    );
    expect(
      isFreeModeDeadEnd(cfg: null, platform: channel),
      isFalse,
      reason: '★ 无 key 但有平台通道 ⇒ 非死路（web 垫付真诊断，§4-488 ③ 受控例外）',
    );
    expect(
      isFreeModeDeadEnd(cfg: null, platform: null),
      isTrue,
      reason: '无 key + 无通道 ⇒ 死路',
    );

    // 负向①：把谓词退化成「只判 cfg」——L-B 那一象限必须变红
    bool onlyCfg({LlmConfigValues? cfg, PlatformQuotaChannel? platform}) =>
        cfg == null;
    expect(
      onlyCfg(cfg: null, platform: channel),
      isTrue,
      reason: '这就是错法的表现：有通道也会被判成死路 ⇒ 误杀 web 垫付',
    );
    expect(
      onlyCfg(cfg: null, platform: channel) !=
          isFreeModeDeadEnd(cfg: null, platform: channel),
      isTrue,
      reason: '两式在该象限必须不同 —— 否则本判据没有鉴别力',
    );
  });
}
