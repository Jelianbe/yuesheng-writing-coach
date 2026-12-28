// ─────────────────────────────────────────────────────────────
// App 启动门测试 — 首启功能引导（批次63）
//
// 覆盖路径：
//   1. 未看过引导（onboarding_completed 未写）→ 显示 OnboardingFlow
//   2. 引导完成（走完引导点「开始使用」）→ 落库标记 + 进主壳（书架）
//   3. 已看过引导（onboarding_completed=true）→ 直接主壳
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/main.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/features/bookshelf/bookshelf_page.dart';
import 'package:writingcoach/features/onboarding/api_config_nudge.dart';
import 'package:writingcoach/features/onboarding/onboarding_flow.dart';
import 'package:writingcoach/features/writing/writing_page.dart';

import 'helpers/mock_secure_storage.dart';

/// 直读 `app_state` 单键值（null = 该行不存在）。
///
/// T-20261220-01 OB-1 之后 `api_config_hint_seen` 已无仓储 API，验「有没有被写」
/// 只能直读表 —— 这也正是本条要钉的事实（库内无该行 = 死写入已清）。
Future<String?> _appStateValue(AppDatabase db, String key) async {
  final row = await (db.select(
    db.appStates,
  )..where((t) => t.key.equals(key))).getSingleOrNull();
  return row?.value;
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp() {
    return ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const YueshengApp(),
    );
  }

  testWidgets('#1 首次启动（未看过引导）→ 显示 OnboardingFlow', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingFlow), findsOneWidget);
    expect(find.text('我是月笙'), findsOneWidget);
    // 未进主壳
    expect(find.byType(BookshelfPage), findsNothing);
  });

  testWidgets('#2 完成引导 → 写标记 + 进主壳', (tester) async {
    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    // 走完引导：循环点「下一步」直到末页按钮「开始使用」出现。
    // ★ 不硬编码页数：`OnboardingFlow._pages` 已由 3 页增至 5 页
    //   （a64b50bb 增「怎么开始」、1f4abb61 增「配置 API」）⇒ 硬编码点击数必红。
    // 注：6b04d639 曾把问卷(onboarding_questionnaire)的 6 页误当引导页数改坏本测试，
    // 73acfaed 还原为 3 页；本次改为「走到末页为止」，两错皆不再复现。
    // 引导页末页按钮「开始使用」与任意页标题可能重名，故用按钮精确 finder。
    var advanced = false;
    for (var i = 0; i < 10; i++) {
      if (find.widgetWithText(FilledButton, '开始使用').evaluate().isNotEmpty) {
        advanced = true;
        break;
      }
      expect(
        find.text('下一步'),
        findsOneWidget,
        reason: '非末页应恰有一个「下一步」（当前第 ${i + 1} 页）',
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
    }
    expect(advanced, isTrue, reason: '循环 10 次仍未走到引导末页');
    await tester.tap(find.widgetWithText(FilledButton, '开始使用'));
    await tester.pumpAndSettle();

    // 已进主壳（书架）
    expect(find.byType(OnboardingFlow), findsNothing);
    expect(find.byType(BookshelfPage), findsOneWidget);

    // 落库标记
    final done = await AppStateRepository(db).getOnboardingCompleted();
    expect(done, isTrue);
  });

  testWidgets('#3 已看过引导 → 直接主壳', (tester) async {
    await AppStateRepository(db).setOnboardingCompleted(true);

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingFlow), findsNothing);
    expect(find.byType(BookshelfPage), findsOneWidget);
  });

  // ─────────────────────────────────────────────────────────────
  // P3（T-20261126-06 · R-027 批号「2026-11-26 四项全批 A」· R3 补测）
  //
  // 缺陷（2026-11-26 当时）：`onboarding_flow_test.dart` 的 P3/P3b 两条**只断回调路由**
  // （skipped==1 / completed==0）。回调被调用 ≠ 标志被写入。
  //
  // ★ 2026-12-20 口径变更（T-20261220-01 断线 OB-1 · 舰长裁「删写入，不留等消费」）：
  // 本条原先钉的是「跳过把 `api_config_hint_seen` 落库为 true」。该 flag 自
  // T-20261204-15（nudge 改「每次」）起**零消费者**，写入是死写入；仓储的
  // getter/setter 已整体删除 ⇒ 判据改为：
  //   ① 「跳过」必须把 `onboarding_completed` 落库为 true（真消费者：启动分流）；
  //   ② 「跳过」**不得**再产生 `api_config_hint_seen` 行（死写入已清，反面对照）。
  // 变红条件：main.dart 恢复写该 key ⇒ ② 红；跳过不落 onboarding_completed ⇒ ① 红。
  // ─────────────────────────────────────────────────────────────
  testWidgets('P3 端到端：跳过 → onboarding 落库 + 不再产生 api_config_hint_seen 行', (
    tester,
  ) async {
    final repo = AppStateRepository(db);
    // 前置：不预置任何标志，复现真实首启态
    expect(
      await repo.getOnboardingCompleted(),
      isFalse,
      reason: '前置：本用例要求 onboarding_completed 未被预置',
    );
    expect(
      await _appStateValue(db, 'api_config_hint_seen'),
      isNull,
      reason: '前置：本用例要求 api_config_hint_seen 在库内不存在',
    );

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();

    expect(find.byType(OnboardingFlow), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();

    // ★ 核心判据①（本用例存在的主要理由）：onboarding_completed 落库。
    expect(
      await repo.getOnboardingCompleted(),
      isTrue,
      reason: '「跳过」必须把 onboarding_completed 落库为 true（只验证回调被调用是假绿）',
    );
    // ★ 核心判据②（T-20261220-01 OB-1）：死写入已清 ⇒ 库内不得出现该行。
    expect(
      await _appStateValue(db, 'api_config_hint_seen'),
      isNull,
      reason:
          '「跳过」不得再写 api_config_hint_seen（零消费者 ⇒ 死写入，'
          'T-20261220-01 已删；恢复写入 ⇒ 本例红）',
    );

    // 跳过也须进主壳（不能被隐私弹窗或标志写入阻断）
    //
    // ★ R1 统计口径的活文档（`§4-573` 裁定）：到主壳的点击数**恒为 2** ——
    //   [点1 跳过] + [点2 隐私「我知道了」]。隐私告知是合规弹层，
    //   **跳过的用户也要看**（`main.dart:223-235` 末尾 `_maybeShowPrivacyNotice()`），
    //   它不会因为跳过引导就不弹。
    //   ⇒ 所以 P3 的收益**不是**「把 2 次点击降到 1 次」，而是
    //     「首次诊断前不再多一次 API nudge」——总打断 **3 → 2**。
    //   下面用 `if` 而不是硬断言弹层存在：`maybeShowPrivacyNoticeOnce` 内部
    //   有「已确认则静默跳过」的短路，硬断言会在预置了该标志时误红。
    if (find.text('我知道了').evaluate().isNotEmpty) {
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
    }
    expect(find.byType(OnboardingFlow), findsNothing);
    expect(find.byType(BookshelfPage), findsOneWidget);
  });

  // ─────────────────────────────────────────────────────────────
  // P3 端到端（后半段）：跳过之后的**用户可见终态** —— 0 字章节点「诊断本章」
  // 时不得弹「还未配置 AI 服务商 API」。
  //
  // ⚠️ 诚实标注：本条**单独看无鉴别力**。P2（T-20261126-05）已把字数校验
  //   上移到 nudge 之前 ⇒ 0 字时 nudge 根本不执行，无论 flag 写没写都不弹。
  //   ⇒ 保留它是为了钉住用户可见终态（回归护栏），真正的鉴别力在上一条
  //     的「库内无 api_config_hint_seen 行」这条反面对照。不要被它的绿误导。
  // ─────────────────────────────────────────────────────────────
  testWidgets('P3 端到端（终态）：跳过之后 0 字诊断不弹 API 引导', (tester) async {
    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    final msId = await msRepo.createManuscript(title: '回归作品');
    final emptyChapterId = await chRepo.createChapter(
      msId,
      title: '空章节',
      content: '',
    );

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    if (find.text('我知道了').evaluate().isNotEmpty) {
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
    }

    // 进写作页（同一 DB，沿用「跳过」写下的 flag）
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: WritingPage(chapterId: emptyChapterId, manuscriptId: msId),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('aiChatFab')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断本章'));
    await tester.pumpAndSettle();

    expect(
      find.text('还未配置 AI 服务商 API'),
      findsNothing,
      reason: '0 字应先报字数不足（P2 顺序）；nudge 现为每次口径，本路径根本不执行 nudge',
    );
    expect(
      find.text('这一轮没读到可诊断的正文（该章正文不足 100 字），未开始诊断。'),
      findsOneWidget,
      reason: '0 字应先报字数不足（P2 顺序）',
    );
  });

  // ─────────────────────────────────────────────────────────────
  // P3 端到端（下游消费）：越过「跳过」之后，诊断/对话入口共用的唯一 helper
  // `maybeShowApiConfigNudge` **仍然弹**（频次＝每次，T-20261204-15 舰长裁）。
  //
  // ★ 2026-12-20（T-20261220-01 OB-1）：原先前置断言「flag 已由跳过写下」连同
  //   flag 本身一并删除（该 key 零消费者）。本条保留的价值是**反面**的：
  //   若有人把一次性闸门加回来（读某个 flag 就不弹），本例必红。
  // 不用 LLM、不依赖真实网络。
  // ─────────────────────────────────────────────────────────────
  testWidgets('P3 端到端（下游消费）：跳过之后 nudge 仍照弹（无一次性闸门）', (tester) async {
    final storage = MockSecureStorage()..install();
    addTearDown(storage.uninstall);

    await tester.pumpWidget(buildApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    if (find.text('我知道了').evaluate().isNotEmpty) {
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();
    }

    storage.reads.clear();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => maybeShowApiConfigNudge(context, db),
                child: const Text('触发 nudge'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('触发 nudge'));
    await tester.pumpAndSettle();

    // ★ 2026-12-04 口径（T-20261204-15 · 舰长裁「甲案 + 删」）：
    //   一次性语义已被推翻 ⇒ nudge 必须**每次照弹**，不读任何「已看过」标志。
    //   2026-12-20 起该标志已被彻底删除（T-20261220-01 OB-1），本条只留正向判据。
    expect(
      find.text('还未配置 AI 服务商 API'),
      findsOneWidget,
      reason: 'frequency=每次 ⇒ 走过「跳过」也必须弹（把一次性闸门加回 ⇒ 本例必红）',
    );
  });
}
