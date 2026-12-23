// ─────────────────────────────────────────────────────────────
// main — 应用入口
// 复刻 yuesheng-android/src/app/_layout.tsx
//
// 接入：
//   - ProviderScope（Riverpod 状态管理）
//   - go_router（StatefulShellRoute 3 Tab + /chat 顶层）
//   - 批次2（2.1）：全局错误钩子（runZonedGuarded / FlutterError / PlatformDispatcher）
//     → error_logs；DB ready 前入内存队列，appDatabaseProvider 首读时 flush
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/database/database.dart';
import 'data/repositories/app_state_repository.dart';
import 'data/repositories/chapter_repository.dart';
import 'data/repositories/manuscript_repository.dart';
import 'data/repositories/pilot_metrics_repository.dart';
import 'data/repositories/volume_repository.dart';
import 'providers/app_error_observer.dart';
import 'providers/app_providers.dart';
import 'router/app_router.dart';
import 'services/anon_id_store.dart';
import 'services/error_handler.dart';
import 'services/interaction_event_service.dart';
import 'features/app_settings/theme_controller.dart';
import 'package:writingcoach/features/onboarding/onboarding_flow.dart';
import 'package:writingcoach/features/landing/landing_gate.dart';
import 'package:writingcoach/features/landing/web_landing_page.dart';
import 'widgets/privacy_notice_dialog.dart';
import 'widgets/whats_new_launcher.dart';
import 'package:writingcoach/widgets/ui_overlay_host.dart';
import 'config/app_localization.dart';

/// 演示数据种子开关（默认关闭；`flutter run --dart-define=SEED_DEMO=true`
/// 开启——批次89 卷分组效果演示用，正常打包运行不受影响）
const _seedDemo = bool.fromEnvironment('SEED_DEMO');

void main() {
  // 批次55：冷启动基线观测——main 到首帧耗时（仅 debug 留痕，建基线待真实设备采集）
  final coldStartWatch = Stopwatch()..start();
  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized(); // T-20261209-01：与 runApp 同 zone，防 Zone mismatch
      // 批次2（2.1）：错误钩子先行注册——早于 DB ready 的错误先入内存队列
      ErrorHandler.instance.installErrorHandlers();
      runApp(
        const ProviderScope(
          // 入档批次：ProviderObserver 全局拦截（provider 失败 → error_logs）
          observers: [AppErrorObserver()],
          child: YueshengApp(),
        ),
      );
      // 首帧构建/绘制完成后记录耗时
      WidgetsBinding.instance.addPostFrameCallback((_) {
        coldStartWatch.stop();
        debugPrint(
          '[批次55 冷启动] main→首帧 ${coldStartWatch.elapsedMilliseconds}ms（仅观测）',
        );
        // §4-516：匿名设备标识注入（首帧后 ⇒ 不阻塞冷启动；失败 ⇒ 不发键）
        unawaited(
          AnonIdStore.loadOrCreate().then((v) {
            InteractionEventService.anonId = v;
          }),
        );
      });
    },
    (error, stack) {
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'uncaught',
        message: error.toString(),
        stack: stack.toString(),
      );
    },
  );
}

// buildAppTheme / buildDarkTheme 已迁至 lib/theme/app_theme.dart（2026-09-20 主题架构）。
// 主题选择经 lib/theme/theme_registry.dart + theme_controller.dart 单一真源驱动。

/// 应用根组件（批次63：首启功能引导门）
///
/// 启动时读 AppStateRepository.getOnboardingCompleted()：
///   - null（加载中）：空白页（避免闪烁）
///   - false（未看过引导）：全屏 OnboardingFlow，完成后写标记进主壳
///   - true（已看过）：直接进主壳（MaterialApp.router）
/// DB 异常静默放行进主壳（引导不阻断核心使用）
class YueshengApp extends ConsumerStatefulWidget {
  const YueshengApp({super.key});

  @override
  ConsumerState<YueshengApp> createState() => _YueshengAppState();
}

class _YueshengAppState extends ConsumerState<YueshengApp> {
  bool? _introDone;

  @override
  void initState() {
    super.initState();
    _checkIntro();
    // 主题：首帧后从 app_state 水合（幂等，读失败保持 light）
    unawaited(ref.read(themeControllerProvider.notifier).hydrate());
  }

  Future<void> _checkIntro() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final done = await AppStateRepository(db).getOnboardingCompleted();
      // 演示数据种子（SEED_DEMO）：仅演示模式注入，不阻塞 UI
      unawaited(_seedDemoIfEmpty());
      // ADR-C121：试点埋点——每次冷启动记录 app_opened（用户级，session 记 ''）
      unawaited(_recordAppOpened(db));
      if (!mounted) return;
      setState(() => _introDone = done);
      if (done) runWhatsNewCheck(rootNavigatorKey, AppStateRepository(db));
    } catch (_) {
      // DB 初始化失败：静默放行进主壳，引导不阻断核心使用
      if (!mounted) return;
      setState(() => _introDone = true);
    }
  }

  /// 试点 app_opened 埋点：写入失败静默（绝不阻断启动）。
  Future<void> _recordAppOpened(AppDatabase db) async {
    try {
      await PilotMetricsRepository(
        db,
      ).recordEvent(sessionId: '', eventType: PilotEventTypes.appOpened);
    } catch (_) {
      // 埋点失败仅跳过
    }
  }

  /// 演示数据注入（仅 `--dart-define=SEED_DEMO=true` 时生效）：
  ///   - 空库：预置作品「山月记」+ 卷「第一卷/第二卷」+ 章节（第一卷 2 章 + 未分卷 1 章）；
  ///   - 已有作品（无卷）：自动补「第一卷」（现有章节移入）+ 空「第二卷」；
  /// 并标记引导已完成——打开即见卷分组效果，无需手动造数。
  Future<void> _seedDemoIfEmpty() async {
    if (!_seedDemo) return;
    try {
      final db = ref.read(appDatabaseProvider);
      await AppStateRepository(db).setOnboardingCompleted(true);
      final msRepo = ManuscriptRepository(db);
      final volRepo = VolumeRepository(db);
      final chRepo = ChapterRepository(db);
      final manuscripts = await msRepo.listManuscripts();
      if (manuscripts.isEmpty) {
        final msId = await msRepo.createManuscript(title: '山月记');
        final v1 = await volRepo.createVolume(msId, title: '第一卷');
        await volRepo.createVolume(msId, title: '第二卷');
        await chRepo.createChapter(
          msId,
          title: '第一章：晨雾',
          content: '晨雾里，他推开了窗。\n\u3000\u3000山脊在雾中若隐若现。',
          volumeId: v1,
        );
        await chRepo.createChapter(
          msId,
          title: '第二章：夜行',
          content: '夜行的人，影子被月光拉得很长。',
          volumeId: v1,
        );
        await chRepo.createChapter(msId, title: '散章', content: '一段尚未分卷的随想。');
        debugPrint('[SEED_DEMO] 演示数据已注入（山月记 + 2 卷 + 3 章）');
      } else {
        // 已有作品无卷 → 补卷让分组效果立即可见
        for (final ms in manuscripts) {
          final vols = await volRepo.listVolumes(ms.id);
          if (vols.isNotEmpty) continue;
          final v1 = await volRepo.createVolume(ms.id, title: '第一卷');
          for (final c in await chRepo.listChapters(ms.id)) {
            await volRepo.setChapterVolume(c.id, v1);
          }
          await volRepo.createVolume(ms.id, title: '第二卷');
          debugPrint('[SEED_DEMO] 已为作品「${ms.title}」补卷（第一卷 + 第二卷）');
        }
      }
    } catch (e) {
      debugPrint('[SEED_DEMO] 注入失败: $e');
    }
  }

  Future<void> _completeIntro() async {
    try {
      final db = ref.read(appDatabaseProvider);
      await AppStateRepository(db).setOnboardingCompleted(true);
    } catch (e) {
      // 降级行为保留：标记写入失败也继续进入主页（否则用户会卡在引导页）。
      // 代价是下次启动仍会看到引导页——此前静默吞掉，无从追溯。
      debugPrint('[Intro] 引导完成标记写入失败，下次启动将重复引导: $e');
      // 采集由 guardRepoWrite 负责，勿再加（T-20261126-09）。
    }
    if (!mounted) return;
    setState(() => _introDone = true);
    // v0.1 发布批：轮播是问卷之前的第一级首启，「跳过」也走这里。
    // 跳过轮播的用户可能不再经过问卷直接开聊，隐私告知须在此兜底触发（一次性）。
    await _maybeShowPrivacyNotice();
  }

  /// ★ P3（T-20261126-06 · R-027 批号「2026-11-26 四项全批 A」）：
  /// 「跳过」的合并完成 —— 一次动作写两个标志。
  ///
  /// **口径订正（R1 裁定 · 2026-11-26）**：本注释此前写的「改前 3 次点击 /
  /// 改后 1 次点击」两个数**均已作废**（把「打断次数」与「点击数」混为一谈，
  /// 且漏算了合规不可删的隐私确认）。
  /// 正确口径：**跳过 onboarding 后的总打断次数 3 → 2**。
  ///
  /// 改前：跳过 → 首次诊断弹 nudge「稍后」→ 再确认 = **3 次打断**。
  /// 改后：跳过同时写 `onboarding_completed` + `api_config_hint_seen`
  /// ⇒ 首次诊断不再弹 nudge ⇒ **2 次打断**（跳过 + 隐私确认）。
  ///
  /// ★ **到主壳的点击数恒为 2**（= 跳过 + 隐私确认），改前改后相同 ——
  /// 隐私告知属合规必需项，**不可删**，故「≤1 次点击」恒不可达，勿再照抄。
  ///
  /// **代价（已获舰长明示接受）**：跳过的用户不再收到一次性 API 配置提示，
  /// 改为只靠「设置 → API」入口。onboarding 5 页文案一字未动。
  ///
  /// 只挂在「跳过」上；末页「开始使用」仍走 `_completeIntro`（值得看引导的人
  /// 也可能值得看一眼 Key 提示）。
  ///
  /// ★ T-20261220-01（断线 OB-1 · 删写入，不留等消费）：原 `setApiConfigHintSeen(true)`
  /// 已删。该 key 自 T-20261204-15 起**零消费者**——`api_config_nudge.dart` 的一次性
  /// 闸门已摘（nudge 改「每次」），`AppStateRepository.getApiConfigHintSeen` 在生产
  /// 代码零调用 ⇒ 写进去没人读，是死写入，还让「跳过不再收到 API 提示」这条口径
  /// 留下假象。删除后**行为不变**（无人读 ⇒ 写与不写等价）。上文的「3→2 次打断」
  /// 保留为历史记录，实际生效机制已是 nudge 频次口径（每次弹），不再靠本 flag。
  Future<void> _completeIntroBySkip() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final repo = AppStateRepository(db);
      await repo.setOnboardingCompleted(true);
    } catch (e) {
      debugPrint('[Intro] 跳过时标志写入失败（不阻断进主壳）: $e');
    }
    if (!mounted) return;
    setState(() => _introDone = true);
    await _maybeShowPrivacyNotice();
  }

  /// 轮播结束后的一次性隐私与费用告知（与问卷路径共用同一 flag，先到先弹）。
  Future<void> _maybeShowPrivacyNotice() async {
    if (!mounted) return;
    // 主界面 MaterialApp.router 在下一帧才挂载，先等帧再取 Navigator context
    await WidgetsBinding.instance.endOfFrame;
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final appState = AppStateRepository(ref.read(appDatabaseProvider));
    await maybeShowPrivacyNoticeOnce(ctx, appState, isWeb: isWebSurface());
  }

  @override
  Widget build(BuildContext context) {
    final done = _introDone;
    // 主题单一真源：注册表按当前 ThemeId 出 ThemeData；themeMode 恒 light
    // ⇒ 强制使用 `theme`（即所选主题），不跟随系统（系统深色在 ColorOS 上不可控）。
    final theme = themeDataFor(ref.watch(themeControllerProvider));
    if (done == false) {
      // 批次63：首启功能引导页。
      // web 首访改走**站点门面**（发版 + 试用挂同一个 web，`§4-498`，舰长裁「留」）：
      // 门面替代 `OnboardingFlow` 后，其第 5 页「去 DeepSeek 官网填 Key」那条
      // web 死路不再可达（web 上 API 配置卡被掩码，`settings_page.dart:419`）。
      // 判定只有一处，见 `landing_gate.dart`（可注入，避免裸 `kIsWeb` 造恒绿判据）。
      return MaterialApp(
        title: '月笙写作教练',
        debugShowCheckedModeBanner: false,
        theme: theme,
        themeMode: ThemeMode.light,
        home: shouldShowLanding()
            ? WebLandingPage(onStart: _completeIntro)
            // P3：跳过 → 合并写两标志；末页「开始使用」仍走 _completeIntro
            : OnboardingFlow(
                onComplete: _completeIntro,
                onSkip: _completeIntroBySkip,
              ),
      );
    }
    if (done == null) {
      // 引导标记读取中：空白页，避免主题闪烁
      return MaterialApp(
        title: '月笙写作教练',
        debugShowCheckedModeBanner: false,
        theme: theme,
        themeMode: ThemeMode.light,
        home: const Scaffold(body: SizedBox.shrink()),
      );
    }
    return MaterialApp.router(
      title: '月笙写作教练',
      theme: theme,
      themeMode: ThemeMode.light,
      locale: kAppLocale,
      supportedLocales: kAppSupportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      routerConfig: appRouter,
      debugShowCheckedModeBanner: false,
      // 入档批次：全局 Toast/Dialog 覆盖层（纯增量能力）
      builder: (context, child) =>
          Stack(children: [?child, const UiOverlayHost()]),
    );
  }
}
