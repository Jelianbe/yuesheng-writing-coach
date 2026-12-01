// ─────────────────────────────────────────────────────────────
// growth_tab_refresh_integration_test — 成长面刷新「集成层」计数（T-20261201-02）
//
// 【为什么必须单开一个文件、且必须用真实 appRouter】
//   组件级测试（test/providers/growth_refresh_test.dart）把 GrowthPage 直接挂在
//   `MaterialApp(home: GrowthPage())` 下，**没有 StatefulShellRoute**
//   ⇒ 它证明不了「切 Tab 保活」这个前提，也数不出「一进 + 三切」的调用数。
//   本文件挂**真实 `appRouter`（含 `StatefulShellRoute.indexedStack`）**，
//   点真实底栏 `NavigationBar`，只数 `loadGrowthData` 的调用次数。
//
// 【★ 本文件刻意**不**实现任务卡 AC1 的字面断言「三次切 Tab ⇒ 4 次」】
//   AC1 写于 D1-c 设计冻结之前，它预设的修法是「切 Tab 就重载」。
//   实际落地的 D1-c 采用的是另一种修法：**写入侧置脏 ⇒ 信号 ⇒ 重载**。
//   两者对用户的效果相同（切回成长 Tab 看到新数字），但代价差一个数量级：
//     · 切 Tab 即重载：每次切到成长 Tab 都跑 11 个 `Future.wait`
//       （`_loadGrowthDataParallel` 实测 11 项），而其中绝大多数切换并无数据变化；
//     · 写入侧置脏：只在真的落库之后重载一次。
//   ⇒ 若照字面实现 AC1，「无写入也刷新」会被钉成**正确行为**，
//     等于把性能事故写进判据。故本文件按**实际契约**重写为两条互补断言：
//     A. 无写入时切 Tab **不得**触发重载（负向对照；防「每切必刷」退化成正确）
//     B. 有写入（信号自增）时**恰**重载一次，且此时处于非成长 Tab
//        （证明保活页面收到信号，用户切回来看到的是新数据）
//   留痕：任务卡 §九 订正四。
//
// 【计数口径】
//   只数 `loadGrowthData` 的**进入次数**（子类 `super` 之前自增），
//   不数 `build` 次数、不读 `isLoading` 跳变 —— 后者在并发重入下会漏计。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/features/growth/growth_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/growth_providers.dart';
import 'package:writingcoach/router/app_router.dart';
import 'package:writingcoach/router/app_routes.dart';

/// 计数替身：真 DB、真逻辑，只多记一笔「被调用了几次」。
///
/// 为什么不在 `GrowthPage` 外挂监听器数 `isLoading` 跳变：
/// `loadGrowthData` 首行同步置 `isLoading = true`，若两次调用在同一个
/// microtask 批次内背靠背发生，监听器只看到一次 false→true 跳变 ⇒ **漏计**。
/// 直接在方法入口自增没有这个问题。
class _CountingGrowthStore extends GrowthStore {
  // 注意：父类构造参数名是 `_db`（私有命名参数），无法用 `super.db` 转发 ——
  // 那样会触发 `matching_super_parameters` 并要求与 `_db` 同名。显式传位。
  _CountingGrowthStore(AppDatabase db) : super(db);

  int loadCalls = 0;

  @override
  Future<void> loadGrowthData() async {
    loadCalls++;
    await super.loadGrowthData();
  }
}

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late _CountingGrowthStore store;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = _CountingGrowthStore(db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        growthStoreProvider.overrideWith((ref) => store),
      ],
    );
    // 全局 `appRouter` 是单例，跨用例会留着上一次的栈位置 ⇒ 每例显式归位。
    appRouter.go(AppRoutes.bookshelf);
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: appRouter),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 点底栏第 [index] 个 Tab（0 书架 / 1 对话 / 2 成长）。
  ///
  /// 用 `NavigationDestination` 的图标定位而不是文字：底栏文字「成长」在
  /// GrowthPage 内部也可能出现，`find.text` 会撞。
  Future<void> tapTab(WidgetTester tester, int index) async {
    const icons = [
      Icons.menu_book_outlined,
      Icons.chat_outlined,
      Icons.trending_up_outlined,
    ];
    await tester.tap(find.byIcon(icons[index]).last);
    await tester.pumpAndSettle();
  }

  testWidgets('① 首次进入成长 Tab ⇒ 恰好加载 1 次（initState 那条入口还在）', (tester) async {
    await pumpApp(tester);
    expect(store.loadCalls, 0, reason: '初始在书架 Tab，成长页尚未创建');

    await tapTab(tester, 2);

    expect(find.byType(GrowthPage), findsOneWidget);
    expect(
      store.loadCalls,
      1,
      reason: '首进成长 Tab 必须**恰好**加载一次：少了页面永久空/转圈，多了是重复请求',
    );
  });

  testWidgets('② 无写入时反复切 Tab ⇒ 不得触发任何重载【负向对照】', (tester) async {
    await pumpApp(tester);
    await tapTab(tester, 2);
    expect(store.loadCalls, 1, reason: '前置：首进 1 次');

    // 三次「离开 → 回来」，期间**没有任何写操作**
    for (var i = 0; i < 3; i++) {
      await tapTab(tester, 0);
      await tapTab(tester, 2);
    }

    expect(
      store.loadCalls,
      1,
      reason:
          '无写入的切 Tab 不得重载 —— 每次切到成长 Tab 都重载会白跑 11 个 '
          'Future.wait（`_loadGrowthDataParallel`）。此断言是本文件的核心：'
          '它禁止把「每切必刷」当成修法（那是性能事故，不是修复）',
    );
  });

  testWidgets('③ 非成长 Tab 期间置脏 ⇒ 保活页面收到信号并恰重载 1 次', (tester) async {
    await pumpApp(tester);
    await tapTab(tester, 2);
    expect(store.loadCalls, 1, reason: '前置：首进 1 次');

    // 切到书架（成长页被 indexedStack 保活，不是销毁）
    await tapTab(tester, 0);
    expect(store.loadCalls, 1, reason: '切走本身不得触发重载');

    // 模拟「刚做完一次训练/诊断并落库」：写侧置脏
    container.read(growthRefreshSignalProvider.notifier).state++;
    await tester.pumpAndSettle();

    expect(
      store.loadCalls,
      2,
      reason:
          '置脏信号必须触发**恰好一次**重载，且发生在用户仍停在别的 Tab 时'
          '（这样切回成长 Tab 时数据已经就绪，而不是切回后才开始转圈）',
    );

    // 切回成长 Tab：数据已就绪，**不应**再补一次
    await tapTab(tester, 2);
    expect(store.loadCalls, 2, reason: '切回不应额外重载 —— 数据在切回前已经刷过');
  });

  testWidgets('④ 连续多次置脏 ⇒ 每次都重载（漏信号才是缺陷）', (tester) async {
    await pumpApp(tester);
    await tapTab(tester, 2);
    expect(store.loadCalls, 1);

    for (var i = 0; i < 3; i++) {
      container.read(growthRefreshSignalProvider.notifier).state++;
      await tester.pumpAndSettle();
    }

    expect(
      store.loadCalls,
      4,
      reason:
          '三次置脏 ⇒ 4 次累计（1 首进 + 3 置脏）。这条与 ② 互补：'
          '② 证「无写入不刷」，④ 证「有写入必刷」——单有 ② 会退化成「永不刷新也全绿」',
    );
  });

  testWidgets('⑤ 抗过删：成长页保活证明（切走再回来不重建 State）', (tester) async {
    await pumpApp(tester);
    await tapTab(tester, 2);
    final firstState = tester.state(find.byType(GrowthPage));

    await tapTab(tester, 0);
    await tapTab(tester, 2);

    expect(
      identical(tester.state(find.byType(GrowthPage)), firstState),
      isTrue,
      reason:
          '`StatefulShellRoute.indexedStack` 必须保活成长页 State。'
          '一旦变成 false，本文件 ②③④ 的「无 initState 重跑」前提全部失效，'
          '那些用例会变成在测另一条链路（假绿）',
    );
    expect(store.loadCalls, 1, reason: '保活的直接推论：切走再回来不重跑 initState ⇒ 不新增加载');
  });
}
