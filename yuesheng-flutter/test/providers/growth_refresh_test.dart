// ─────────────────────────────────────────────────────────────
// growth_refresh_test — 成长面反馈断链（T-20261201-02）
//
// 覆盖两个**互相独立**的断点：
//   AC3（B 警）：`pilotMetricsSummaryProvider` 非 autoDispose 且无 invalidate
//                ⇒ 写入新 anchor_probe 后重读仍是旧 AER（卡永久冻结）
//   AC1（A 警 · 组件级）：`growthRefreshSignalProvider` 自增必须触发
//                `loadGrowthData`（切 Tab 不重跑 initState）
//
// 真 DB 范式照抄 test/providers/growth_providers_test.dart：
// `AppDatabase.forTesting(NativeDatabase.memory())` + ProviderContainer overrides。
//
// ⚠️ 口径边界：AC1 的**调用计数**（任务卡要求「三次切 Tab 后恰 4 次」）需要
//    真实 StatefulShellRoute + 底栏点击，属集成层；本文件只断言「信号自增 ⇒
//    确实发生了一次重载」（状态层面可证），不做假绿计数。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/pilot_metrics_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/features/growth/growth_detail_page.dart';
import 'package:writingcoach/features/growth/growth_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/growth_providers.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  /// 造一条 anchor_probe payload（协议版本 1）。
  ///
  /// `codes` 是每次引文的锚定状态码列表；`ok_exact` 计入 AER 分子，
  /// `fail` 计入分母不计分子（见 services/pilot_metrics_summary.dart
  /// 的 kAnchoredStatusCodes）。
  String anchorPayload(List<String> codes) => jsonEncode({
    'v': 1,
    'sem': true,
    'src': 200,
    'syn': 1,
    'emp': 0,
    'n': codes.length,
    'items': [
      for (var i = 0; i < codes.length; i++)
        {'s': 'S001', 'k': codes[i], 'o': 1, 'l': 10, 'h': '原文片段$i'},
    ],
  });

  Future<void> writeAnchorProbe(List<String> codes) async {
    final sessionId = await SessionRepository(db).createBlankSession();
    await PilotMetricsRepository(db).recordEvent(
      sessionId: sessionId,
      eventType: PilotEventTypes.anchorProbe,
      payload: anchorPayload(codes),
    );
  }

  group('AC3（B 警）· AER 卡必须能感知新写入', () {
    test('provider 不自失效（修复在 UI 层）· 防 autoDispose 偷懒修法', () async {
      // ⚠️ 本用例**不挂 UI**，只有 `container.read(provider.future)`。
      //    修复落在 growth_page.dart 的 ref.listen（UI 层），所以修复上线后
      //    本用例**仍然全绿、永远绿** —— 它不是「AER 缺陷已修」的证据。
      //
      // 它真正钉死的是两个**设计事实**：
      //   ① provider 层不自我失效：invalidate 是 UI 层（信号回调）的职责，
      //      provider 不该自己重算。正向证据见下一个用例（插 invalidate ⇒ 50）。
      //   ② **禁止用 `autoDispose` 代替 invalidate**：这是最容易被选中的
      //      「偷懒修法」，但 pilot_metric_event 表零索引、无 LIMIT、只增不减
      //      （E1 已确认）⇒ 卡片滚出屏就丢缓存、回来就全表重扫 = 性能事故；
      //      且卡在屏外期间读数为空，掉落态会闪。
      //      一旦有人把本 provider 改成 autoDispose，下面的断言立刻变红。
      await writeAnchorProbe(['ok_exact', 'ok_exact']);
      final first = await container.read(pilotMetricsSummaryProvider.future);
      expect(first, isNotNull);
      expect(first!.aerPercent, 100);
      expect(first.evidenceCount, 2);

      // 再写一条全失败 ⇒ 累计 2/4 = 50%
      await writeAnchorProbe(['fail', 'fail']);

      // 不 invalidate，直接重读：读到的必须是首屏那份旧读数（保活的证明）
      final second = await container.read(pilotMetricsSummaryProvider.future);
      expect(
        second!.aerPercent,
        100,
        reason:
            'provider 必须保活不自我重算（否则 AER 卡在无信号时抖动）；'
            '要更新请走 invalidate，不要用 autoDispose 顶替',
      );
      expect(second.evidenceCount, 2, reason: '新写入的那条根本没被读到');

      // ── autoDispose 反向守卫 ──
      // `isAutoDispose` getter 在 riverpod 2.6.1 **不存在**（实测编译失败：
      // "The getter 'isAutoDispose' isn't defined for the type
      //  'FutureProvider<PilotMetricsSummary?>'"），故改用行为判据：
      // 让 scheduler 跑一轮（`container.pump` 会清理无人监听的 autoDispose
      // element），再读一次。
      //   非 autoDispose ⇒ element 保活，仍是同一个 future、仍是 100/2；
      //   autoDispose    ⇒ element 已被清，重建重算得 50/4 且 future 换新。
      // 实测判别力：非 autoDispose `identical=true, aer=100`；
      //            改成 autoDispose 后 `identical=false, aer=50`。
      final beforePump = container.read(pilotMetricsSummaryProvider.future);
      await container.pump();
      await container.pump();
      final afterPump = container.read(pilotMetricsSummaryProvider.future);
      expect(
        identical(beforePump, afterPump),
        isTrue,
        reason:
            'pump 后仍须是同一个 future ⇒ element 未被 autoDispose 清理。'
            '变成 false 说明有人给 pilotMetricsSummaryProvider 加了 '
            'autoDispose（零索引全表重扫 + 屏外掉数据），请改回 invalidate 方案',
      );
      final afterPumpValue = await afterPump;
      expect(
        afterPumpValue!.aerPercent,
        100,
        reason: 'pump 后若重算成 50 ⇒ 同样证明 element 被清理重算了',
      );
      expect(afterPumpValue.evidenceCount, 2);
    });

    test('插 invalidate ⇒ 重读反映新写入（红因是「没失效」而非「不重算」）', () async {
      await writeAnchorProbe(['ok_exact', 'ok_exact']);
      final first = await container.read(pilotMetricsSummaryProvider.future);
      expect(first!.aerPercent, 100);

      await writeAnchorProbe(['fail', 'fail']);

      // 与上一个用例的唯一差异：这一句
      container.invalidate(pilotMetricsSummaryProvider);

      final second = await container.read(pilotMetricsSummaryProvider.future);
      expect(second!.aerPercent, 50, reason: '累计 anchored=2 / total=4');
      expect(second.evidenceCount, 4);
      expect(second.aerPercent, lessThan(first.aerPercent!));
    });
  });

  group('AC1（A 警 · 组件级）· 刷新信号必须触发重载', () {
    testWidgets('信号自增 ⇒ 发生一次重载；不自增 ⇒ 不发生', (tester) async {
      // 先让 store 完成首轮加载（不再处于初值 isLoading=true）
      await container.read(growthStoreProvider.notifier).loadGrowthData();
      expect(container.read(growthStoreProvider).isLoading, false);

      // 计数器**只装一次**：每次调用都新建 listen 会各自从 0 起算，
      // 那样测的是「新建监听器收到的历史」而不是重载次数（首版踩过）。
      // `loadGrowthData` 首行同步置 isLoading=true ⇒ false→true 跳变即一次重载。
      var reloads = 0;
      var wasLoading = container.read(growthStoreProvider).isLoading;
      container.listen(growthStoreProvider, (prev, next) {
        if (!wasLoading && next.isLoading) reloads++;
        wasLoading = next.isLoading;
      }, fireImmediately: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: GrowthPage()),
        ),
      );
      await tester.pumpAndSettle();

      // GrowthPage.initState 的首帧后回调会触发一次加载 ⇒ 等它落地再取基线
      await tester.pumpAndSettle();
      final before = reloads;

      // ── 负向对照：不动信号，只多 pump 几次 ──
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(reloads, before, reason: '没有信号就不得自动重载（否则测的是一次性重排）');

      // ── 正向：信号自增 ──
      container.read(growthRefreshSignalProvider.notifier).state++;
      await tester.pumpAndSettle();

      expect(reloads, before + 1, reason: '信号自增必须触发恰好一次 loadGrowthData');
    });

    testWidgets('信号自增 ⇒ AER 卡数据也被失效（接线级，不只看 provider 层）', (tester) async {
      // 为什么要单列这一条：上面 AC3 两个用例只证明「provider 不 invalidate
      // 就不重算」——它们是**纯容器**用例，把 live 接线删掉照样全绿
      // （实测：注掉 growth_page 的 ref.invalidate 后 AC3 仍 3/3 通过）。
      // 本条从真实页面出发，把「信号 → 失效」这段接线纳入判据。
      await writeAnchorProbe(['ok_exact', 'ok_exact']);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: GrowthPage()),
        ),
      );
      await tester.pumpAndSettle();

      final first = await container.read(pilotMetricsSummaryProvider.future);
      expect(first!.aerPercent, 100, reason: '首屏：2 条引文全中');

      // 页面已挂载后写入新数据（模拟「刚做完一次诊断」）
      await writeAnchorProbe(['fail', 'fail']);

      // 切回 Tab 的信号
      container.read(growthRefreshSignalProvider.notifier).state++;
      await tester.pumpAndSettle();

      final second = await container.read(pilotMetricsSummaryProvider.future);
      expect(
        second!.aerPercent,
        50,
        reason:
            '信号必须让 AER 卡重新读库（anchored=2 / total=4），'
            '而不是把首屏读数挂到 App 重启',
      );
      expect(second.evidenceCount, 4);
    });
  });

  group('D1-a 详情页 · 冷启动兜底 且 三态都不重复请求', () {
    // 详情页有三个不经过成长 Tab 的直达入口（chat_messages_controller.dart:43、
    // writing_coach_panel_message_list.dart:312/:319）。若把 initState 的加载
    // 整段删掉，这些路径会永久转圈（实测 −20）。
    //
    // 判据必须用 GrowthStore.hasRequestedLoad，**不能**用 GrowthState 的公共字段：
    // `GrowthState` 构造默认 isLoading=true，`loadGrowthData()` 首行也置
    // isLoading=true ⇒「从未加载」与「正在加载」在 state 上结构完全相同
    // （isLoading=true, profile=null, error=null），公共字段区分不出这两者。
    //
    // 下面四条把判据的四种组合全钉死（含**正向对照**：只有冷启动那一格允许
    // 发起加载，其余三格都不得发起）—— 否则「四条都断言不调用」会恒绿。
    testWidgets('① 冷启动（从未发起过加载）⇒ 恰好发起 1 次【正向对照】', (tester) async {
      await SessionRepository(db).createBlankSession();

      // 先在**真 store** 上确认默认值：这保证下面替身的 `requested: false`
      // 与线上冷启动同态，而不是靠替身自说自话。
      expect(
        container.read(growthStoreProvider.notifier).hasRequestedLoad,
        isFalse,
        reason: '前置：真 store 冷态时 hasRequestedLoad 必须是 false',
      );
      expect(
        container.read(growthStoreProvider).isLoading,
        isTrue,
        reason: '注意：冷态 isLoading 就是 true —— 这正是不能拿 isLoading 当判据的原因',
      );

      final scripted = _ScriptedGrowthStore(
        db,
        initial: const GrowthState(),
        requested: false,
      );
      await _pumpScriptedDetailPage(tester, db, scripted);
      await tester.pumpAndSettle();

      expect(scripted.loadCalls, 1, reason: '冷启动必须**恰好**补一次加载：少了永久转圈，多了就是重复请求');
      expect(
        scripted.hasRequestedLoad,
        isTrue,
        reason: '发起后标志必须翻转，否则第二次进详情页会再补一次',
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('② 加载中（isLoading=true, profile=null）⇒ 不得再发请求', (tester) async {
      // 这一格是 lead 指出的漏洞之一：`profile == null` 判据会在这里
      // 重复发起一次 11 项 Future.wait。
      final store = _ScriptedGrowthStore(
        db,
        initial: const GrowthState(isLoading: true),
        requested: true,
      );
      await _pumpScriptedDetailPage(tester, db, store);

      await tester.pump();
      await tester.pump();

      expect(
        store.loadCalls,
        0,
        reason: '加载中不得重复请求（11 项 Future.wait 会被打两遍），应当等着',
      );
    });

    testWidgets('③ 失败态（isLoading=false, profile=null, error≠null）⇒ 不得自动重试', (
      tester,
    ) async {
      // lead 指出的另一个漏洞：`profile == null` 判据会在 error 态静默重试，
      // 与「重试是用户显式动作（body 内按钮）」冲突。
      final store = _ScriptedGrowthStore(
        db,
        initial: const GrowthState(isLoading: false, error: 'boom'),
        requested: true,
      );
      await _pumpScriptedDetailPage(tester, db, store);

      await tester.pumpAndSettle();

      expect(store.loadCalls, 0, reason: '失败态不自动重试 —— 重试走详情页 body 内的按钮');
      expect(
        find.text('重新加载'),
        findsOneWidget,
        reason: '失败态应渲染带「重新加载」按钮的错误视图，而不是转圈',
      );
    });

    testWidgets('④ 已成功加载后再进详情页 ⇒ 不重复 reload', (tester) async {
      await SessionRepository(db).createBlankSession();

      // 先让 store 加载好（等价于「用户已经在成长 Tab 看过一轮」）
      await container.read(growthStoreProvider.notifier).loadGrowthData();
      expect(container.read(growthStoreProvider).profile, isNotNull);

      var reloads = 0;
      var wasLoading = container.read(growthStoreProvider).isLoading;
      container.listen(growthStoreProvider, (prev, next) {
        if (!wasLoading && next.isLoading) reloads++;
        wasLoading = next.isLoading;
      }, fireImmediately: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: GrowthDetailPage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        reloads,
        0,
        reason:
            '已加载态下进详情页不得强制 reload —— 那正是'
            '「进详情看到新数字、按返回主页跳回旧数字」的成因',
      );
    });
  });
}

/// 用可编排替身挂载详情页：新建一个容器，把 `growthStoreProvider` override 成 [store]。
///
/// 为什么不直接摆真 store 的 state：`StateNotifier.state` 的 setter 是
/// `@protected`，外部写入会触发 `invalid_use_of_protected_member`；而且判据
/// 落在 `hasRequestedLoad`（意图位），只能在子类里覆写。
///
/// 新容器经 `addTearDown` 自行回收，不动 `setUp` 建的那个。
Future<void> _pumpScriptedDetailPage(
  WidgetTester tester,
  AppDatabase db,
  _ScriptedGrowthStore store,
) {
  final fresh = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      growthStoreProvider.overrideWith((ref) => store),
    ],
  );
  addTearDown(fresh.dispose);
  return tester.pumpWidget(
    UncontrolledProviderScope(
      container: fresh,
      child: const MaterialApp(home: GrowthDetailPage()),
    ),
  );
}

/// 可编排的 [GrowthStore] 测试替身：指定初始 state 与「是否已发起过加载」，
/// 并统计 [loadGrowthData] 被真正调用的次数。
///
/// 为什么要替身而不是直接在真 store 上摆 state：判据落在 `hasRequestedLoad`
/// （store 层的「意图」位，与 `GrowthState` 的「表象」正交），而
/// 「加载中」与「从未加载」在 `GrowthState` 上结构完全相同 ⇒ 只有覆写这个
/// 意图位，才能把「加载中 / 失败 / 冷启动」三格分别摆出来。
class _ScriptedGrowthStore extends GrowthStore {
  _ScriptedGrowthStore(
    AppDatabase db, {
    required GrowthState initial,
    required this.requested,
  }) : _requested = requested,
       super(db) {
    state = initial;
  }

  /// 初值：是否「已发起过加载」。
  final bool requested;
  bool _requested;
  int loadCalls = 0;

  @override
  bool get hasRequestedLoad => _requested;

  @override
  Future<void> loadGrowthData() async {
    loadCalls++;
    // 与真实现同步翻转（真实现里这行在 super 内部；此处显式写以便 `requested:
    // false` 的冷启动用例能观察到「发起后标志翻转」）
    _requested = true;
    await super.loadGrowthData();
  }
}
