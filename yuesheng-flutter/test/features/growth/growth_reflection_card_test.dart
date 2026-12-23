// ─────────────────────────────────────────────────────────────
// growth_reflection_card_test — E-8 思考题回顾卡片的**表现层**一跳
//
// 链路（T-20261206-01 修复后）：
//   assistant+chat 消息 → session_repository `_extractReflectionQuestions`
//     → reflection_question 表（pending 行）
//     → growth_page `ReflectionQuestionsCard.listPending`
//     → `_buildList` 渲染问句 +「已想过」
//     → `_markReviewed` → ReflectionQuestionRepository.markReviewed
//     → status='reviewed' / review_count+1 / next_review_at=now+1d
//     → InteractionEventService.record(eventType:'reflection_reviewed')
//
// **本文件只覆盖最后一跳（表现层）**。表里「怎么有行」由
// test/data/repositories/session_repository_test.dart 的 11 例负责（先红后绿已验）。
// 故本文件的夹具**直接写表**，不复跑上游抽取 —— 这是分工，不是缺口：
// 上游抽取与下游渲染各有独立判据，互不代偿。
//
// 【测的是哪个 widget】`ReflectionQuestionsCard`（growth_page.dart:738，公开类型），
// 而非整页 `GrowthPage`。降级理由：GrowthPage 的 `initState` 会
// `loadGrowthData()` 拉起 11 项并行查询 + `pilotMetricsSummaryProvider`，
// 与本卡片的渲染/点击无关；而 `_buildEmpty` / `_buildList` / `_markReviewed`
// 三处**全部**在 `ReflectionQuestionsCard` 内（growth_page.dart:784 / 807 / 761），
// 挂它就等于挂被测代码本身，未替换任何实现。
//
// 【真库纪律】`AppDatabase.forTesting(NativeDatabase.memory())`，仓储走真实
// `ReflectionQuestionRepository`（不 mock repository、不 mock drift）。
//
// 【埋点断言怎么落】`InteractionEventService.record` 是静态方法，但其 sender /
// endpoint / configured 均有 `@visibleForTesting` 注入口 ⇒ 注入捕获式 sender
// 读真实 JSON 行，不断言「内部调用次数」。
//
// 【期望侧一律钉字面量】：'已想过' / '暂无待回顾的思考题' / '思考题回顾' 全部手写，
// 不调用生产常量或生产函数生成期望值（否则断言永真，见 false-green skill ⑦）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/app_palette.dart';
import 'package:writingcoach/contracts/service_ports_registry.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/reflection_question_repository.dart';
import 'package:writingcoach/features/growth/growth_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/services/interaction_event_port_adapter.dart';
import 'package:writingcoach/services/interaction_event_service.dart';
import 'package:writingcoach/theme/app_theme.dart';

/// 一条真实形态的思考题（问号结尾、正文 8–80 字、符号 0 个）——
/// 与 session_repository_test 的口径锚一致，便于将来对账上游。
const String _kQuestion = '你觉得这一段最想留给读者的是什么？';
const String _kSessionId = 'sess-e8-card-1';
const String _kQuestionId = 'rq-e8-card-1';

const String _kBtnReviewed = '已想过';
const String _kEmptyHint = '暂无待回顾的思考题';
const String _kEmptyHeader = '思考题回顾';

int _nowSec() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

int _oneDaySec() => 86400;

void main() {
  late AppDatabase db;

  /// 捕获到的埋点行（decode 后的真实 JSON 行，不是调用计数）。
  late List<Map<String, Object?>> sentRows;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sentRows = <Map<String, Object?>>[];

    // 批 3 端口倒置：仓储经注册表取埋点适配器，否则 record 落空实现。
    bindInteractionEventPort(const InteractionEventPortAdapter());

    // 注入口：VM 测试无 dart-define ⇒ 恒未配置 ⇒ 不注入就永远不发，
    // 「没发」与「埋点被删」外观相同 ⇒ 必须注入才能让这一跳可观测。
    InteractionEventService.debugConfiguredOverride = true;
    InteractionEventService.debugEndpointOverride =
        'https://telemetry.test.local';
    InteractionEventService.debugKeyOverride = 'test-key';
    InteractionEventService.anonId = null;
    InteractionEventService.debugSenderOverride = (uri, headers, body) async {
      final decoded = jsonDecode(utf8.decode(body)) as List<dynamic>;
      sentRows.addAll(decoded.cast<Map<String, Object?>>());
      return 201;
    };
  });

  tearDown(() async {
    // 静态注入口跨用例会泄漏（下一个文件也可能读同一静态）⇒ 必须复位。
    resetServicePortsForTest();
    InteractionEventService.debugConfiguredOverride = null;
    InteractionEventService.debugEndpointOverride = null;
    InteractionEventService.debugKeyOverride = null;
    InteractionEventService.debugSenderOverride = null;
    InteractionEventService.resetNotConfiguredWarningForTest();
    await db.close();
  });

  /// 走**真实仓储**写一行思考题（不直写 SQL、不 mock repository）。
  ///
  /// `AppDatabase` 的 sqlite3 与用例同 isolate，但 `testWidgets` 体内是 fakeAsync
  /// 时序 ⇒ 库操作一律经 `tester.runAsync` 走真实异步，避免「await 挂到永不推进的
  /// 计时器」这种外观像「断言过期」的假红。
  Future<void> seedQuestion(
    WidgetTester tester, {
    required String id,
    required String question,
    String? status,
    int? nextReviewAt,
  }) async {
    await tester.runAsync(
      () => ReflectionQuestionRepository(db)
          .insertQuestions(<ReflectionQuestionsCompanion>[
            ReflectionQuestionsCompanion.insert(
              id: id,
              sessionId: _kSessionId,
              messageId: Value<String>('msg-$id'),
              question: question,
              status: status == null
                  ? const Value<String>.absent()
                  : Value<String>(status),
              // 到期时间放在过去，模拟「已到期待回顾」，并使其排在同批首位。
              nextReviewAt: Value<int>(nextReviewAt ?? _nowSec() - 60),
            ),
          ]),
    );
  }

  Future<ReflectionQuestion> readRow(WidgetTester tester, String id) async {
    final row = await tester.runAsync(
      () => (db.select(
        db.reflectionQuestions,
      )..where((t) => t.id.equals(id))).getSingle(),
    );
    return row!;
  }

  /// 只挂被测卡片本身（真 DB 经 provider 注入，未替换任何实现）。
  Future<void> pumpCard(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          // 用生产主题构建：注册 AppPalette / AppTypography 扩展，
          // 否则 context.palette 回退 light 并刷告警（不是错，但会掩盖配错）。
          theme: buildTheme(AppPalette.light, Brightness.light),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: ReflectionQuestionsCard(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // ───────────────────────────────────────────────────────────
  // #A 正向：表有 pending 行 ⇒ 渲染列表态
  // ───────────────────────────────────────────────────────────
  testWidgets('A 表有 pending 行 ⇒ 空态文案缺席且「已想过」在册', (tester) async {
    await seedQuestion(tester, id: _kQuestionId, question: _kQuestion);
    await pumpCard(tester);

    // 阳性对照先跑（false-green ①/⑧）：没有这两条，「缺席」与「整棵树没建」
    // 外观完全相同；对照一律用 findsAtLeastNWidgets，不用 findsOneWidget。
    expect(
      find.text('思考题回顾（1）'),
      findsAtLeastNWidgets(1),
      reason: '阳性对照：列表态表头（含真实条数 1）必须在册，证明卡片真的渲染了',
    );
    expect(
      find.text(_kQuestion),
      findsAtLeastNWidgets(1),
      reason: '阳性对照：待回顾的问句正文必须渲染（证明取到的是真内容，不是空串）',
    );

    expect(
      find.text(_kBtnReviewed),
      findsAtLeastNWidgets(1),
      reason: '有 pending 行 ⇒「已想过」按钮必须渲染（修复缺失时本行红）',
    );
    expect(
      find.text(_kEmptyHint),
      findsNothing,
      reason: '有 pending 行时不得同时渲染空态文案「$_kEmptyHint」',
    );
  });

  // ───────────────────────────────────────────────────────────
  // #B 正向：点击按钮 ⇒ 三值齐变 + 埋点上报 + 列表刷新
  // ───────────────────────────────────────────────────────────
  testWidgets(
    'B 点「已想过」⇒ status/review_count/next_review_at 三值齐变且上报 reflection_reviewed',
    (tester) async {
      await seedQuestion(tester, id: _kQuestionId, question: _kQuestion);
      await pumpCard(tester);

      expect(
        find.text(_kBtnReviewed),
        findsAtLeastNWidgets(1),
        reason: '前置：按钮必须在册，否则下面的 tap 是空点（tap 不到即用例无效）',
      );

      final beforeSec = _nowSec();
      await tester.tap(find.text(_kBtnReviewed).first);
      await tester.pumpAndSettle();
      final afterSec = _nowSec();

      final row = await readRow(tester, _kQuestionId);

      expect(
        row.status,
        'reviewed',
        reason: '点击后该行 status 必须由 pending 改为 reviewed',
      );
      expect(
        row.reviewCount,
        1,
        reason: '首次回顾 ⇒ review_count 必须为 1（不是 0、不是 2）',
      );
      expect(
        row.nextReviewAt,
        inInclusiveRange(beforeSec + _oneDaySec(), afterSec + _oneDaySec()),
        reason:
            '首次回顾按 1/3/7/14 间隔推进 ⇒ next_review_at 必须落在 now+1 天；'
            '窗口由点击前后的墙钟夹住（容差 0），不同实现取值（写死 0 / 写死 now）都会掉出窗口',
      );

      // 埋点：读真实 JSON 行，不断言「调用次数」。
      expect(
        sentRows,
        hasLength(1),
        reason: 'markReviewed 必须恰好上报 1 条事件（0 条 = 埋点被删；2 条 = 重复上报）',
      );
      expect(
        sentRows.single['event_type'],
        'reflection_reviewed',
        reason: '上报事件类型必须是云端 CHECK 白名单值 reflection_reviewed',
      );
      expect(
        sentRows.single['session_tag'],
        _kSessionId,
        reason: 'session_tag 必须取该行的 sessionId（否则该事件不可归因）',
      );
      final payload = sentRows.single['payload'] as Map<String, Object?>;
      expect(
        payload['review_count'],
        1,
        reason: 'payload.review_count 必须与落库的 review_count 同值（1）',
      );
      expect(
        payload.containsKey('question'),
        isFalse,
        reason: '隐私口径 §4-513 续：只发回顾次数，问句文本（学员对话衍生内容）不出网',
      );

      // 刷新：_markReviewed 后 setState 重载 ⇒ 唯一 pending 行已消失，回到空态。
      expect(
        find.text(_kEmptyHint),
        findsOneWidget,
        reason: '标记后重载列表 ⇒ 唯一 pending 行不再列出，卡片回到空态',
      );
      expect(
        find.text(_kBtnReviewed),
        findsNothing,
        reason: '重载后无可回顾行 ⇒「已想过」按钮必须消失（否则说明列表没刷新）',
      );
    },
  );

  // ───────────────────────────────────────────────────────────
  // #C 阳性对照：表无 pending 行 ⇒ 空态（缺这条，#A 的「按钮出现」无法
  //    排除「页面恒渲染列表态」这种反向假绿）
  // ───────────────────────────────────────────────────────────
  testWidgets('C 阳性对照 · 表无 pending 行 ⇒ 空态文案在册且无「已想过」', (tester) async {
    await pumpCard(tester);

    expect(
      find.text(_kEmptyHeader),
      findsAtLeastNWidgets(1),
      reason: '阳性对照：空态卡片确实渲染了（表头「$_kEmptyHeader」不带条数即空态形态）',
    );
    expect(
      find.text(_kEmptyHint),
      findsOneWidget,
      reason: '无 pending 行 ⇒ 必须显示「$_kEmptyHint」',
    );
    expect(
      find.text(_kBtnReviewed),
      findsNothing,
      reason: '空态不得出现「已想过」按钮（与 #A 成对：同一 widget 两态必须不同）',
    );
  });

  // ───────────────────────────────────────────────────────────
  // #D 鉴别力夹具：表里**有行但不是 pending** ⇒ 仍空态
  //    没有这条，「表为空 ⇒ 空态」与「没有 pending ⇒ 空态」被混为一谈，
  //    listPending 的 status 过滤被摘掉时 #C 照样绿。
  // ───────────────────────────────────────────────────────────
  testWidgets('D 表有行但 status=reviewed ⇒ 不进待回顾列表（钉住 status 过滤）', (tester) async {
    await seedQuestion(
      tester,
      id: 'rq-e8-reviewed',
      question: '这一段为什么不留白？',
      status: 'reviewed',
      nextReviewAt: _nowSec() - 30,
    );
    await pumpCard(tester);

    expect(
      find.text(_kEmptyHeader),
      findsAtLeastNWidgets(1),
      reason: '阳性对照：卡片已渲染（空态表头在册）',
    );
    expect(
      find.text('这一段为什么不留白？'),
      findsNothing,
      reason: 'status=reviewed 的行不得出现在待回顾列表 —— 摘掉 listPending 的 status 过滤时本行红',
    );
    expect(find.text(_kBtnReviewed), findsNothing, reason: '已回顾的行不再需要「已想过」按钮');
    // 反向锚：该行确实在库里（否则上面两条 findsNothing 可能只是没写进去）。
    await readRow(tester, 'rq-e8-reviewed');
  });
}
