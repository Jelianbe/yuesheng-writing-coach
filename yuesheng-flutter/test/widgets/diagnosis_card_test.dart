// ─────────────────────────────────────────────────────────────
// DiagnosisCard 组件测试
//
// 对齐 RN DiagnosisCard.tsx 核心结构 + 月色竹青视觉
// 覆盖：
//   #1 基础渲染：问题数 + 标签行 + 矿物色严重度
//   #2 展开/收起：点击 header 展开后看到症候证据、改写建议
//   #3 空态：syndromes=0 显示"本次未发现显著问题"
//   #4 严重度配色：L1/L2/L3 对应矿物色
//   D5B-1~4 确认栏：三按钮 / 认同落库 / 不认同 / 无 session 不渲染
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// drift 与 flutter_test 都导出 isNull（前者是顶层函数 isNull(Expression)，
// 后者经 matcher 导出同名的 Matcher 常量），具名导入以消歧。
import 'package:matcher/matcher.dart' as matcher;

import 'package:writingcoach/config/app_theme.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/services/diagnosis_service.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/services/teaching_state_cache.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/widgets/diagnosis_card.dart';

/// 基础渲染包装：ProviderScope（DiagnosisCard 为 Consumer 组件）
Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(home: Scaffold(body: child)),
);

/// 交互批 P0-2：确认/质疑落库**必然失败**的诊断服务（测失败路径反馈用）。
/// 覆盖 confirm/dispute 两个写入口；其余方法保持真实实现（本测试不触）。
class _ThrowingDiagnosisService extends DiagnosisService {
  _ThrowingDiagnosisService({
    required super.diagnosisRepo,
    required super.studentModelRepo,
  });

  @override
  Future<void> confirmDiagnosis(
    String sessionId,
    String syndromeId,
    String syndromeName,
    Severity severity, {
    String level = 'confirmed',
  }) async {
    throw StateError('test-confirm-diagnosis-fail');
  }

  @override
  Future<void> disputeDiagnosis(
    String sessionId,
    String syndromeId,
    String syndromeName, {
    String? reason,
  }) async {
    throw StateError('test-dispute-diagnosis-fail');
  }
}

/// 交互批 C113 G3-a：记录型 disputeDiagnosis fake——捕获 reason 实参与调用次数，
/// 用于守「≥5 字闸」与「理由透传」两条此前零覆盖的 UI 护栏。
class _RecordingDiagnosisService extends DiagnosisService {
  _RecordingDiagnosisService({
    required super.diagnosisRepo,
    required super.studentModelRepo,
  });

  final List<String?> disputeReasons = [];
  int disputeCallCount = 0;

  @override
  Future<void> disputeDiagnosis(
    String sessionId,
    String syndromeId,
    String syndromeName, {
    String? reason,
  }) async {
    disputeCallCount++;
    disputeReasons.add(reason);
  }
}

/// 测试专用：**只放行 sessions 表查询、其余 SELECT 一律抛错**的 QueryExecutor。
///
/// 用途仅一个（§4-551 判据）：造出「**反查是唯一存活的重建来源**」这一条件。
///
/// 依据（已逐条核源码）：卡片 `initState` 里四个异步任务，
///   `_loadTeachingStates` / `_loadTrends` / `_loadHistoryExcluded`
///   三者的失败路径都是 `catch (_) {}` **静默**，且 catch 内**没有 setState**；
///   只有 `_resolveChapterId` 查的是 `sessions` 表。
/// ⇒ 让非 sessions 的 SELECT 抛错，上述三个任务就全部静默退出、**不产生重建**；
///   而反查成功 ⇒ 界面若要更新，**只可能**来自它自己的 setState。
///
/// ★ 这条路是对前三次失败的收束（过程如实登记，防后人重走）：
///   ① 「点展开后断言」：修复前也绿 —— 点击的 setState 顺带刷出了 `_chapterId`；
///   ② 「零交互 pump 几帧」：修复前仍绿 —— 内存库下四个任务同批次完成，
///      探针实测无 setState 时 `frame=0 false / frame=1 true`；
///   ③ 「`Future.delayed` 延迟反查」：**测试永久挂起**（9 分钟无返回）——
///      `testWidgets` 的 fake async 区里 dt 真实定时器不被 pump 推进；
///   ④ 「Completer 门控反查」：变异态确实红了，但红法是
///      `did not complete`（3 分 16 秒超时）——**环境判死，不是断言判红**，
///      两者外观都是 `Some tests failed` 但含义完全不同，不可采信。
///   ⇒ 本版（V5）不依赖任何时序控制，只依赖「谁被允许活着」，最稳。
///
/// **仅测试侧使用**，不进 lib/，产品代码零改动。
class _OnlySessionsExecutor extends QueryExecutor {
  _OnlySessionsExecutor(this._inner);

  final QueryExecutor _inner;

  /// 被拒的非 sessions SELECT 条数（用于断言「兄弟任务确实被掐断了」）。
  int blockedSelects = 0;

  static bool _isSessionsSelect(String statement) {
    final lower = statement.toLowerCase();
    return lower.contains('from "sessions"') ||
        lower.contains("from 'sessions'");
  }

  @override
  SqlDialect get dialect => _inner.dialect;

  @override
  Future<bool> ensureOpen(QueryExecutorUser user) => _inner.ensureOpen(user);

  @override
  Future<List<Map<String, Object?>>> runSelect(
    String statement,
    List<Object?> args,
  ) {
    if (!_isSessionsSelect(statement)) {
      blockedSelects++;
      // 抛错（而非返回空）：三次兄弟任务的 catch 是**静默且无 setState**，
      // 返回空列表反而会让它们正常走到 setState，把重建来源又搅浑。
      throw StateError('_OnlySessionsExecutor: 非 sessions SELECT 被拒绝');
    }
    return _inner.runSelect(statement, args);
  }

  // 写操作全部放行：本用例需要在 setUp 阶段建稿件/章节/会话。
  @override
  Future<int> runInsert(String statement, List<Object?> args) =>
      _inner.runInsert(statement, args);

  @override
  Future<int> runUpdate(String statement, List<Object?> args) =>
      _inner.runUpdate(statement, args);

  @override
  Future<int> runDelete(String statement, List<Object?> args) =>
      _inner.runDelete(statement, args);

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) =>
      _inner.runCustom(statement, args);

  @override
  Future<void> runBatched(BatchedStatements statements) =>
      _inner.runBatched(statements);

  @override
  TransactionExecutor beginTransaction() => _inner.beginTransaction();

  @override
  QueryExecutor beginExclusive() => _inner.beginExclusive();

  @override
  Future<void> close() => _inner.close();
}

void main() {
  // ── 数据构造：典型诊断 payload ──
  final threeSyndromes = [
    const DiagnosisSyndromeCard(
      syndromeId: 'P001',
      name: '情绪标签化',
      severity: 'L2',
      evidenceCount: 2,
    ),
    const DiagnosisSyndromeCard(
      syndromeId: 'P003',
      name: '视角漂移',
      severity: 'L1',
      evidenceCount: 1,
    ),
    const DiagnosisSyndromeCard(
      syndromeId: 'P010',
      name: '张力不足',
      severity: 'L3',
      evidenceCount: 3,
    ),
  ];

  final actions = ['先处理 P001 情绪标签化，把最刺眼的 3 处改成动作表达', '把视角切换的两处用分节符隔开，保持单视角叙事'];

  group('DiagnosisCard 基础结构', () {
    testWidgets('#1 渲染：问题数/标签行/矿物色严重度', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 3,
            syndromes: threeSyndromes,
            suggestedActions: actions,
            confidence: 0.92,
          ),
        ),
      );

      // Header：问题数
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('3 个问题'), findsOneWidget);

      // 收起态：标签行包含 3 个症候名（用 hitTestable 过滤 SizeTransition 折叠态的详情副本）
      expect(find.text('情绪标签化').hitTestable(), findsOneWidget);
      expect(find.text('视角漂移').hitTestable(), findsOneWidget);
      expect(find.text('张力不足').hitTestable(), findsOneWidget);

      // 矿物色断言：L1 = 竹青淡 #E8F0EE，L2 = 矿物黄 #F5E6B8，L3 = 矿物红 #E8C5C5
      // 复用 #4 的 hasChipWithColor 模式：chip 外层容器特征是有 borderRadius（圆点没有）
      bool hasChipWithBgColor(String label, Color bg) => find
          .byWidgetPredicate((w) {
            if (w is! Container) return false;
            final deco = w.decoration as BoxDecoration?;
            if (deco == null) return false;
            if (deco.color != bg) return false;
            if (deco.borderRadius == null) {
              return false; // 排除圆点（shape=circle，无 borderRadius）
            }
            return find
                .descendant(of: find.byWidget(w), matching: find.text(label))
                .evaluate()
                .isNotEmpty;
          })
          .evaluate()
          .isNotEmpty;

      expect(
        hasChipWithBgColor('视角漂移', const Color(0xFFE8F0EE)),
        isTrue,
        reason: '视角漂移 L1 → 竹青淡背景',
      );
      expect(
        hasChipWithBgColor('情绪标签化', const Color(0xFFF5E6B8)),
        isTrue,
        reason: '情绪标签化 L2 → 矿物黄背景',
      );
      expect(
        hasChipWithBgColor('张力不足', const Color(0xFFE8C5C5)),
        isTrue,
        reason: '张力不足 L3 → 矿物红背景',
      );
    });

    testWidgets('#2 展开：点击 header → 显示症候块 + 改写建议块', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: DiagnosisCard(
              syndromeCount: 3,
              syndromes: threeSyndromes,
              suggestedActions: actions,
              confidence: 0.92,
            ),
          ),
        ),
      );

      // 初始收起：SizeTransition 折叠态，内容不可命中（高度为 0）
      expect(find.text('证据：').hitTestable(), findsNothing);
      expect(find.text('改写建议').hitTestable(), findsNothing);

      // 点 header 展开
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      // 展开后：内容变为可命中
      // 3 个 syndrome × 每个详情块 1 个"证据："
      expect(find.text('证据：').hitTestable(), findsNWidgets(3));
      // 改写建议块（竹青品牌条）
      expect(find.text('改写建议').hitTestable(), findsOneWidget);
      expect(find.textContaining('先处理 P001').hitTestable(), findsOneWidget);
      // 症候名在 chip 行 + 详情块各出现一次 → 2 个
      expect(
        find.text('情绪标签化').hitTestable(),
        findsNWidgets(2),
        reason: '情绪标签化在 chip + 详情块各出现一次',
      );
      expect(
        find.text('视角漂移').hitTestable(),
        findsNWidgets(2),
        reason: '视角漂移在 chip + 详情块各出现一次',
      );
    });

    testWidgets('#3 空态：syndromes=0 → "本次未发现显著问题"标签', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 0,
            syndromes: [],
            suggestedActions: [],
            confidence: 0.7,
          ),
        ),
      );

      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('0 个问题'), findsOneWidget);
      // 空态文案（chip 行 + 详情空态各 1 个，hitTestable 只统计可见的 chip 行）
      expect(find.text('本次未发现显著问题').hitTestable(), findsOneWidget);
    });

    testWidgets('#4 严重度配色：L1/L2/L3', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 3,
            syndromes: threeSyndromes,
            suggestedActions: actions,
            confidence: 1.0,
          ),
        ),
      );

      // L1 视角漂移 → 矿物青淡 #E8F0EE；L2 情绪标签化 → #F5E6B8；L3 张力不足 → #E8C5C5
      // 用 predicate 匹配 syndrome chip 容器颜色
      bool hasChipWithColor(String label, Color color) => find
          .byWidgetPredicate(
            (w) =>
                w is Container &&
                w.child is Row &&
                (w.decoration as BoxDecoration?)?.color == color &&
                find
                    .descendant(
                      of: find.byWidget(w),
                      matching: find.text(label),
                    )
                    .evaluate()
                    .isNotEmpty,
          )
          .evaluate()
          .isNotEmpty;

      expect(
        hasChipWithColor('视角漂移', const Color(0xFFE8F0EE)),
        isTrue,
        reason: '视角漂移 severity=L1 → #E8F0EE',
      );
      expect(
        hasChipWithColor('情绪标签化', const Color(0xFFF5E6B8)),
        isTrue,
        reason: '情绪标签化 severity=L2 → #F5E6B8',
      );
      expect(
        hasChipWithColor('张力不足', const Color(0xFFE8C5C5)),
        isTrue,
        reason: '张力不足 severity=L3 → #E8C5C5',
      );
    });

    testWidgets('G-1 单组症候时不显示组分隔块（ADR-C146 分组）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P018',
                name: '仅描写组症候',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('仅描写组症候'), findsWidgets, reason: '阳性对照：症候详情已渲染');
      // 单组时无分隔块（无第二组需要隔开）
      expect(find.text('描写'), findsNothing, reason: '单组不显示组标题分隔');
      expect(find.text('剧情'), findsNothing);
      expect(find.text('角色'), findsNothing);
      expect(find.text('逻辑'), findsNothing);
    });

    testWidgets('G-2 单一角色组症候时不显示组分隔块', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P007',
                name: '仅角色组症候',
                severity: 'L1',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('仅角色组症候'), findsWidgets, reason: '阳性对照：症候详情已渲染');
      expect(find.text('角色'), findsNothing, reason: '单组不显示组标题分隔');
    });

    testWidgets('G-3 多组症候时按逻辑→剧情→角色→描写分组且组分隔块就位', (tester) async {
      // P016=剧情、P007=角色（真实 ID，反查 presentationGroup）。
      // 用 explanation 文本作顺序锚点（name 会出现在多处，explanation 只在详情块）。
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 2,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P016',
                name: '剧情组症候',
                severity: 'L3',
                evidenceCount: 1,
                explanation: '剧情组说明',
              ),
              DiagnosisSyndromeCard(
                syndromeId: 'P007',
                name: '角色组症候',
                severity: 'L2',
                evidenceCount: 1,
                explanation: '角色组说明',
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final plotBody = find.text('剧情组说明');
      final characterBody = find.text('角色组说明');
      expect(plotBody, findsOneWidget, reason: '阳性对照：剧情块已渲染');
      expect(characterBody, findsOneWidget);

      // 展示顺序：剧情 → 角色（逻辑/描写组无成员时不出现）
      expect(
        tester.getTopLeft(plotBody).dy,
        lessThan(tester.getTopLeft(characterBody).dy),
        reason: '剧情组应在角色组之前',
      );
    });

    testWidgets('G-4 含 ≥2 条逻辑链症候时显示同源提示', (tester) async {
      // P007（角色空心化）+ P016（过渡生硬）同属逻辑链（kLogicChainSyndromeIds）
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 2,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P007',
                name: '角色空心化',
                severity: 'L2',
                evidenceCount: 1,
              ),
              DiagnosisSyndromeCard(
                syndromeId: 'P016',
                name: '过渡生硬',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('这几条问题可能同源'),
        findsOneWidget,
        reason: '≥2 条逻辑链症候时应显示同源提示',
      );
      expect(find.textContaining('事件逻辑没立住'), findsOneWidget);
    });

    testWidgets('G-5 仅 1 条逻辑链症候时不显示同源提示', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P007',
                name: '角色空心化',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('这几条问题可能同源'), findsNothing, reason: '仅 1 条逻辑链症候不显示同源提示');
    });
  });

  // ── D5-B: 症候确认栏（对齐 RN DiagnosisConfirmationBar）──
  group('D5-B 确认栏', () {
    late AppDatabase db;
    late ProviderContainer container;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      sessionId = await SessionRepository(db).createBlankSession();
      // 先落一条诊断，创建 active_problem 记录（S001）
      await DiagnosisRepository(db).commitDiagnosis(
        DiagnosisInput(
          sessionId: sessionId,
          messageId: 'msg-1',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '情绪标签化', 'severity': 'L2'},
          ],
          suggestedActions: [],
          confidence: 0.8,
        ),
      );
    });

    tearDown(() {
      container.dispose();
      db.close();
    });

    Widget wrapWithSession(Widget child) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: child)),
    );

    DiagnosisCard cardWithSession() => DiagnosisCard(
      syndromeCount: 1,
      syndromes: const [
        DiagnosisSyndromeCard(
          syndromeId: 'S001',
          name: '情绪标签化',
          severity: 'L2',
          evidenceCount: 2,
        ),
      ],
      suggestedActions: const [],
      confidence: 0.8,
      sessionId: sessionId,
    );

    testWidgets('D5B-1 展开后渲染确认栏：prompt + 三按钮', (tester) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );

      // 收起态：确认栏不可见（SizeTransition 折叠）
      expect(find.text('这个诊断符合你的实际情况吗？').hitTestable(), findsNothing);

      // 展开
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      // 确认栏：prompt + 三按钮
      expect(find.text('这个诊断符合你的实际情况吗？'), findsOneWidget);
      expect(find.text('认同'), findsOneWidget);
      expect(find.text('部分认同'), findsOneWidget);
      expect(find.text('不认同'), findsOneWidget);
    });

    testWidgets('批次54 卡片会话级缓存：首次查库写入，重建复用不重查', (tester) async {
      // 清缓存（setUp 的 commitDiagnosis 已失效，此处显式清避免状态残留）
      invalidateTeachingStates(sessionId);

      // 首次渲染 → 走 DB 查询并写入会话级缓存
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();
      expect(
        readCachedTeachingStates(sessionId),
        isA<Map<String, TeachingState>>(),
        reason: '首次加载（DB 查询）后应写入会话级缓存',
      );

      // 销毁重建（模拟 ListView 滚动回收重建）→ 命中缓存，渲染不受影响
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('情绪标签化').hitTestable(), findsOneWidget);
    });

    testWidgets('D5B-2 点击「认同」→ 「已认同」状态 + active_problem 落库 confirmed', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('认同'));
      await tester.pumpAndSettle();

      // UI 状态切换
      expect(find.text('已认同'), findsOneWidget);
      expect(find.textContaining('可以开始针对'), findsOneWidget);
      // 三按钮消失
      expect(find.text('部分认同'), findsNothing);

      // 落库验证：active_problems confirmation_status == confirmed
      final active = await DiagnosisRepository(
        db,
      ).listActiveProblems(sessionId);
      final s001 = active.firstWhere((p) => p.syndromeId == 'S001');
      expect(s001.confirmationStatus, 'confirmed');
    });

    testWidgets('D5B-3 点击「不认同」→ 弹异议对话框 → 填理由提交 → 「已质疑」状态', (tester) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('不认同'));
      await tester.pumpAndSettle();
      // 新行为：先弹"提交异议"对话框，要求说明哪里不对
      expect(find.text('说明你觉得哪里不对（具体到哪一句 / 哪个判断）'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '这一句我觉得判断错了');
      await tester.tap(find.widgetWithText(TextButton, '提交异议'));
      await tester.pumpAndSettle();

      // §4-194：disputed（异议）状态行 = 「已记录异议」，绝不出现「不适用」。
      expect(find.text('已记录异议'), findsOneWidget);
      expect(find.text('可在对话中补充哪里不对'), findsOneWidget);
      expect(
        find.textContaining('不适用'),
        findsNothing,
        reason: 'disputed（异议）态不得含「不适用」字样（§4-194：不适用语义只归 dismissed）',
      );
    });

    testWidgets('D5B-4 sessionId 为 null → 不渲染确认栏', (tester) async {
      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: DiagnosisCard(
              syndromeCount: 1,
              syndromes: const [
                DiagnosisSyndromeCard(
                  syndromeId: 'S001',
                  name: '情绪标签化',
                  severity: 'L2',
                  evidenceCount: 2,
                ),
              ],
              suggestedActions: const [],
              confidence: 0.8,
            ),
          ),
        ),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('这个诊断符合你的实际情况吗？'), findsNothing);
      expect(find.text('认同'), findsNothing);
    });

    testWidgets('D5B-5 点击「部分认同」→ 插入 partial_agreement 卡片（B1）', (tester) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('部分认同'));
      await tester.pumpAndSettle();

      // UI 状态切换为部分认同
      expect(find.text('部分认同'), findsOneWidget);
      expect(find.text('建议继续沟通确认'), findsOneWidget);

      // 落库验证：插入了一条 partial_agreement 消息卡片（B1 生产者接线）
      final messages = await SessionRepository(db).listMessages(sessionId);
      final pa = messages
          .where((m) => m.messageType == 'partial_agreement')
          .toList();
      expect(pa, hasLength(1));
    });

    // ── 交互批 P0-2：失败路径三件套 —— 用户可见反馈 + 保持 pending 可重试 + error_logs 留痕。
    //    判别力设计：若实现退回「空 catch」⇒ SnackBar 与留痕两条断言同时红；
    //    若失败被误当成功（切状态）⇒ pending 断言红。 ──
    Future<void> pumpWithFailingService(WidgetTester tester) async {
      container.dispose(); // 弃用 setUp 的真服务容器，防泄漏（tearDown 释放当前值）
      // overrideWithValue 不执行 provider 本体 ⇒ ErrorHandler 不会被自动 attach，
      // 留痕断言须显式接线（先例：chat_session_controller_test 的 setUp 同款）。
      ErrorHandler.instance.resetForTesting();
      ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
      addTearDown(ErrorHandler.instance.resetForTesting);
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          diagnosisServiceProvider.overrideWithValue(
            _ThrowingDiagnosisService(
              diagnosisRepo: DiagnosisRepository(db),
              studentModelRepo: StudentModelRepository(db),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: cardWithSession()),
            ),
          ),
        ),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
    }

    testWidgets('D5B-6 认同落库失败 → SnackBar 告知 + 保持 pending + error_logs 留痕', (
      tester,
    ) async {
      await pumpWithFailingService(tester);
      await tester.tap(find.text('认同'));
      // SnackBar 有 4s 生命期，pumpAndSettle 会快进掉它 ⇒ 先手动推进入场动画
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // ① NN/g：点了但没成，必须被告知（否则与死按钮不可分）
      expect(find.text('确认失败，请稍后重试'), findsOneWidget);
      // ② 状态未被谎切：仍在 pending（三按钮可重试）
      expect(find.text('部分认同'), findsOneWidget);
      expect(find.text('已认同'), findsNothing);

      // ③ R-028：静默降级必须可追溯 —— error_logs 有 confirmDiagnosis 降级行
      await tester.pumpAndSettle();
      final logs = await ErrorLogRepository(db).queryErrorLogs();
      expect(
        logs.any((l) => l.message.contains('confirmDiagnosis')),
        isTrue,
        reason: '留痕缺失：失败降级未落 error_logs（事后不可追溯）',
      );
    });

    testWidgets(
      'D5B-7 不认同→填理由→提交异议落库失败 → SnackBar 告知 + 保持 pending + error_logs 留痕',
      (tester) async {
        await pumpWithFailingService(tester);
        await tester.tap(find.text('不认同'));
        await tester.pump();
        await tester.pumpAndSettle();
        // 对话框出现，填理由并提交
        await tester.enterText(find.byType(TextField), '这里判断有误');
        await tester.tap(find.widgetWithText(TextButton, '提交异议'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('提交异议失败，请稍后重试'), findsOneWidget);
        expect(find.text('已记录异议'), findsNothing);

        await tester.pumpAndSettle();
        final logs = await ErrorLogRepository(db).queryErrorLogs();
        expect(
          logs.any((l) => l.message.contains('disputeDiagnosis')),
          isTrue,
          reason: '留痕缺失：质疑降级未落 error_logs',
        );
      },
    );

    // ── C113 G3-a：dispute reason UI 护栏（此前 fake 是抛错 fake，无人断言理由实参/字数闸）。──
    Future<void> pumpWithRecordingService(
      WidgetTester tester,
      _RecordingDiagnosisService recording,
    ) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          diagnosisServiceProvider.overrideWithValue(recording),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: cardWithSession()),
            ),
          ),
        ),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
    }

    testWidgets('G3-a：填 ≥5 字理由 → disputeDiagnosis 被调且 reason 实参 == 所填文本', (
      tester,
    ) async {
      final recording = _RecordingDiagnosisService(
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
      );
      await pumpWithRecordingService(tester, recording);

      await tester.tap(find.text('不认同'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '第三句我觉得抢话了');
      await tester.tap(find.widgetWithText(TextButton, '提交异议'));
      await tester.pumpAndSettle();

      expect(recording.disputeCallCount, 1, reason: '≥5 字理由必须真正提交一次');
      expect(
        recording.disputeReasons.single,
        '第三句我觉得抢话了',
        reason: 'reason 实参必须等于学员所填文本（trim 后）',
      );
      expect(find.text('已记录异议'), findsOneWidget);
    });

    testWidgets('G3-a：填 <5 字理由 → disputeDiagnosis 未被调 + 失败 snack', (
      tester,
    ) async {
      final recording = _RecordingDiagnosisService(
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
      );
      await pumpWithRecordingService(tester, recording);

      await tester.tap(find.text('不认同'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '不对');
      await tester.tap(find.widgetWithText(TextButton, '提交异议'));
      // SnackBar 4s 生命期：先推入场动画再断言（pumpAndSettle 会快进掉它）
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        recording.disputeCallCount,
        0,
        reason: '<5 字闸（diagnosis_card.dart:1210）必须拦下，不得调用 disputeDiagnosis',
      );
      expect(find.text('请写具体一些（至少 5 个字），说明哪里不对'), findsOneWidget);
      expect(find.text('已记录异议'), findsNothing);
    });

    testWidgets('G3-a：空串提交 → disputeDiagnosis 未被调', (tester) async {
      final recording = _RecordingDiagnosisService(
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
      );
      await pumpWithRecordingService(tester, recording);

      await tester.tap(find.text('不认同'));
      await tester.pumpAndSettle();
      // 不输入任何文本直接提交 → reason.trim().isEmpty 拦（diagnosis_card.dart:1208）
      await tester.tap(find.widgetWithText(TextButton, '提交异议'));
      await tester.pumpAndSettle();

      expect(recording.disputeCallCount, 0, reason: '空串必须拦下，不得落库');
    });

    // ── 交互批 #8：裁决态持久化（缺陷本体 = _status 硬编码 pending、从不 hydrate）。
    //    重复质疑会累积 shouldUnlockSyndrome 计数（≥2 反驳向解锁）⇒ 是教学态机
    //    数据污染，不只是 UX。特征测试顺序：D5B-8/9 对旧实现必红（钉缺陷），
    //    D5B-10 恒绿（防「一律隐藏」式过度修复）。 ──
    Future<void> confirmThenRebuild(WidgetTester tester, String button) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      // 不认同现在会弹"提交异议"对话框，需填理由再提交（认同无对话框）
      if (button == '不认同') {
        await tester.enterText(find.byType(TextField), '这一句判断有误');
        await tester.tap(find.widgetWithText(TextButton, '提交异议'));
        await tester.pumpAndSettle();
      }
      // 销毁重建 = 退出会话再进（新 State 实例，本地内存态清零）
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle(); // 等 hydrate 异步查询落定
    }

    testWidgets('D5B-8 重建后：已认同的症候直接显示已裁决态，不再提问', (tester) async {
      await confirmThenRebuild(tester, '认同');
      expect(find.text('这个诊断符合你的实际情况吗？'), findsNothing);
      expect(find.text('认同'), findsNothing);
      expect(find.text('已认同'), findsOneWidget);
    });

    testWidgets('D5B-9 重建后：已质疑的症候不再给第二次裁决机会', (tester) async {
      await confirmThenRebuild(tester, '不认同');
      expect(find.text('不认同'), findsNothing);
      expect(find.text('已记录异议'), findsOneWidget);
    });

    testWidgets('D5B-10 负向防护：未裁决症候重建后必须照常提问（勿过度修复）', (tester) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      // 不点任何按钮，直接重建
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      expect(find.text('这个诊断符合你的实际情况吗？'), findsOneWidget);
      expect(find.text('认同'), findsOneWidget);
      expect(find.text('不认同'), findsOneWidget);
    });

    // ── R-027 §4-194：disputed（异议）与 dismissed（永久静音/不适用）两态分治。──
    testWidgets('§4-194 dismissed 永久静音态：「已关闭」+「以后不再提示」承接不适用语义', (tester) async {
      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      // pending 态：出现「这个问题不适用我，以后别报」永久静音链接
      expect(find.text('这个问题不适用我，以后别报'), findsOneWidget);

      // 点链接 → 弹确认框 → 确认「以后都别报」
      await tester.tap(find.text('这个问题不适用我，以后别报'));
      await tester.pumpAndSettle();
      expect(find.text('永久静音此问题？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '以后都别报'));
      await tester.pumpAndSettle();

      // dismissed 态：状态行「已关闭」+ 副提示「以后不再提示（成长页可恢复）」
      expect(find.text('已关闭'), findsOneWidget);
      expect(find.text('以后不再提示（成长页可恢复）'), findsOneWidget);
      // pending 提问句与三按钮消失（已裁决）
      expect(find.text('这个诊断符合你的实际情况吗？'), findsNothing);
      expect(find.text('不认同'), findsNothing);
    });
  });

  // ── 批次8: SyndromeDetailModal 接线（症候 chip 点击 → 详情弹层）──
  group('批次8：SyndromeDetailModal 接线', () {
    late AppDatabase db;
    late ProviderContainer container;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      sessionId = await SessionRepository(db).createBlankSession();
      // 造一条诊断历史，供 syndrome_tracker 聚合
      await DiagnosisRepository(db).commitDiagnosis(
        DiagnosisInput(
          sessionId: sessionId,
          messageId: 'msg-1',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '情绪标签化', 'severity': 'L2'},
          ],
          suggestedActions: [],
          confidence: 0.8,
        ),
      );
    });

    tearDown(() {
      container.dispose();
      db.close();
    });

    testWidgets('D5C-1 点击症候 chip → 打开详情弹层', (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: DiagnosisCard(
                syndromeCount: 1,
                syndromes: const [
                  DiagnosisSyndromeCard(
                    syndromeId: 'S001',
                    name: '情绪标签化',
                    severity: 'L2',
                    evidenceCount: 2,
                  ),
                ],
                suggestedActions: const [],
                confidence: 0.8,
                sessionId: sessionId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 点击症候 chip（收起态标签行可见；详情块被 SizeTransition 折叠 → hitTestable 过滤）→ 弹层
      await tester.tap(find.text('情绪标签化').hitTestable());
      await tester.pumpAndSettle();

      expect(find.text('出现次数'), findsOneWidget);
      expect(find.text('趋势变化'), findsOneWidget);
      expect(find.text('诊断记录'), findsOneWidget);
      expect(find.text('1'), findsOneWidget); // occurrenceCount=1
      expect(find.text('稳定'), findsOneWidget); // 单点 → stable
    });

    testWidgets('D5C-2 无 sessionId → chip 不可点击（无弹层）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'S001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 2,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('情绪标签化').hitTestable());
      await tester.pumpAndSettle();

      expect(find.text('出现次数'), findsNothing);
    });

    testWidgets('批次80 M1 证据区文案名实相符（详情展开态）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'S001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 2,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 批次 D-Evidence：无证据原文（旧数据/未透传）时如实只展示计数，
      // 不再承诺「点击症候可查看详情与趋势」（详情弹层并无证据内容）
      expect(find.textContaining('共 2 处证据'), findsOneWidget);
      expect(find.textContaining('点击症候可查看详情与趋势'), findsNothing);
      expect(find.textContaining('展开证据'), findsNothing);
      expect(find.textContaining('跳转原文'), findsNothing);
    });

    testWidgets('批次 D-Evidence 证据原文可展开查看（有 evidence 列表）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'S001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 2,
                evidence: ['角色生气却写「他很伤心」', '「气得要死」口语直白无描写'],
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 有原文 → 显示可点击入口，展开前原文不可见
      expect(find.textContaining('展开证据（2 处）'), findsOneWidget);
      expect(find.textContaining('他很伤心'), findsNothing);

      await tester.tap(find.textContaining('展开证据（2 处）').hitTestable());
      await tester.pumpAndSettle();

      // 展开后证据原文可见，且可收起
      expect(find.textContaining('收起证据（2 处）'), findsOneWidget);
      expect(find.textContaining('角色生气却写「他很伤心」'), findsOneWidget);
      expect(find.textContaining('气得要死'), findsOneWidget);

      await tester.tap(find.textContaining('收起证据（2 处）').hitTestable());
      await tester.pumpAndSettle();
      expect(find.textContaining('他很伤心'), findsNothing);
    });

    testWidgets('批次80 M2 无跨轮次追踪数据 → 点症候 chip → SnackBar 轻提示', (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: DiagnosisCard(
                syndromeCount: 1,
                syndromes: const [
                  DiagnosisSyndromeCard(
                    syndromeId: 'S999', // 历史仅 S001 → 无追踪数据
                    name: '情节断裂',
                    severity: 'L3',
                    evidenceCount: 1,
                  ),
                ],
                suggestedActions: const [],
                confidence: 0.8,
                sessionId: sessionId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 修复前 tracked==null 静默 return → 现在轻提示
      await tester.tap(find.text('情节断裂').hitTestable());
      await tester.pumpAndSettle();

      expect(find.text('暂无该症候的追踪记录'), findsOneWidget);
      expect(find.text('出现次数'), findsNothing);
    });
  });

  // ── 批次45: 教学状态色点（对齐 RN SyndromeTag P0-3）──
  group('批次45：教学状态色点', () {
    late AppDatabase db;
    late ProviderContainer container;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      sessionId = await SessionRepository(db).createBlankSession();
    });

    tearDown(() {
      container.dispose();
      db.close();
    });

    /// 提交一条诊断（直接 insert diagnosisResults，绕过 commitDiagnosis 记忆合并，
    /// 保证同症候多严重度记录全部落库——画像聚合需要完整历史推断 teachingState）
    Future<void> seedDiagnosis(String severity, int index) async {
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 + index;
      await db
          .into(db.diagnosisResults)
          .insert(
            DiagnosisResultsCompanion.insert(
              id: generateUuid(),
              sessionId: sessionId,
              messageId: 'msg-${generateUuid()}',
              syndromes: Value(
                jsonEncode([
                  {
                    'syndrome_id': 'S001',
                    'name': '情绪标签化',
                    'severity': severity,
                    'evidence': ['例${index + 1}'],
                  },
                ]),
              ),
              suggestedActions: const Value('[]'),
              confidence: const Value(0.8),
              timestamp: Value(ts),
              createdAt: Value(ts),
            ),
          );
    }

    bool hasDotWithColor(Color expected) => find
        .byWidgetPredicate((w) {
          if (w is! Container) return false;
          final deco = w.decoration as BoxDecoration?;
          if (deco == null) return false;
          // 教学状态色点是 6x6 圆点（shape: circle），无 borderRadius
          if (deco.shape != BoxShape.circle) return false;
          return deco.color == expected;
        })
        .evaluate()
        .isNotEmpty;

    testWidgets('#45-1 诊断历史趋势改善（L3→L2→L1→L1）→ 色点显示 consolidating 竹青而非严重度色', (
      tester,
    ) async {
      // 趋势改善历史：teachingState 推断为 consolidating（画像同源）
      await seedDiagnosis('L3', 0);
      await seedDiagnosis('L2', 1);
      await seedDiagnosis('L1', 2);
      await seedDiagnosis('L1', 3);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: DiagnosisCard(
                syndromeCount: 1,
                syndromes: const [
                  DiagnosisSyndromeCard(
                    syndromeId: 'S001',
                    name: '情绪标签化',
                    severity: 'L2',
                    evidenceCount: 2,
                  ),
                ],
                suggestedActions: const [],
                confidence: 0.8,
                sessionId: sessionId,
              ),
            ),
          ),
        ),
      );
      // 等异步 _loadTeachingStates 完成
      await tester.pumpAndSettle();

      // consolidating → AppColors.primary（竹青），而非 L2 严重度色 l2Text
      expect(
        hasDotWithColor(AppColors.primary),
        isTrue,
        reason: '趋势改善历史 → 色点应为 consolidating 竹青',
      );
      expect(hasDotWithColor(AppColors.l2Text), isFalse, reason: '不应再显示严重度色点');
    });

    testWidgets('#45-2 无诊断历史 → 色点回退严重度色（L2 → l2Text）', (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: DiagnosisCard(
                syndromeCount: 1,
                syndromes: const [
                  DiagnosisSyndromeCard(
                    syndromeId: 'S001',
                    name: '情绪标签化',
                    severity: 'L2',
                    evidenceCount: 2,
                  ),
                ],
                suggestedActions: const [],
                confidence: 0.8,
                sessionId: sessionId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 无诊断历史 → teachingState 空 → 回退严重度色点 l2Text
      expect(
        hasDotWithColor(AppColors.l2Text),
        isTrue,
        reason: '无教学状态时应回退严重度色点',
      );
      expect(
        hasDotWithColor(AppColors.primary),
        isFalse,
        reason: '不应错误显示教学状态色',
      );
    });
  });
  group('批次 C：诊断依据区（置信条 + 推理链）', () {
    testWidgets('C1 展开后显示置信条百分比与诊断依据链', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 3,
            syndromes: threeSyndromes,
            suggestedActions: actions,
            confidence: 0.85,
          ),
        ),
      );

      // 折叠态：依据区不可命中（SizeTransition 尺寸为 0）
      expect(find.text('诊断依据').hitTestable(), findsNothing);

      // 点击卡片 header 展开
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      // 依据链 header（默认折叠）
      expect(find.text('诊断依据'), findsOneWidget);
      expect(find.text('4 步'), findsOneWidget);

      // 展开依据链
      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();

      // 步骤内容（诚实派生自 payload：证据 2+1+3=6、症候名、严重度、建议数）
      expect(find.text('文本分析'), findsOneWidget);
      expect(find.textContaining('6 处问题片段'), findsOneWidget);
      expect(find.textContaining('情绪标签化、视角漂移、张力不足'), findsOneWidget);
      expect(find.text('各问题相对轻重'), findsOneWidget);
      expect(find.textContaining('张力不足（严重）'), findsOneWidget);
      expect(find.text('建议生成'), findsOneWidget);
      expect(find.textContaining('2 条改写建议'), findsOneWidget);
    });

    testWidgets('C2 空症候诊断：依据链显示未匹配提示', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 0,
            syndromes: const [],
            suggestedActions: const [],
            confidence: 0.2,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();

      expect(find.text('未匹配到已知症候'), findsOneWidget);
      expect(find.text('生成 0 条改写建议'), findsOneWidget);
    });
  });

  // ── 批次 D-B：归因步骤（focus_reason 接线）──
  group('批次 D-B：诊断依据链「归因」步骤', () {
    testWidgets('D1 有 focus_reason：归因随卡片展开即可见（批次 N10 提出折叠外）', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 3,
            syndromes: threeSyndromes,
            suggestedActions: actions,
            confidence: 0.85,
            focusReason: '本轮先处理情绪标签化，因为它同时影响读者代入与后续视角稳定性',
          ),
        ),
      );

      // 只展开卡片本身：批次 N10 起归因不再需要第二次点击「诊断依据」
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(
        find.text('归因'),
        findsOneWidget,
        reason: '归因应随卡片展开即见（折叠层数由 2 降为 0）',
      );
      expect(
        find.textContaining('本轮先处理情绪标签化'),
        findsOneWidget,
        reason: 'focus_reason 原文应展示（不摘要、不改写）',
      );
      // 「诊断依据」链恒为 4 步推理步骤（归因不再是链首步——语义错层已修正）
      expect(find.text('4 步'), findsOneWidget);

      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();
      // 原 4 步仍在，且归因移出链后展开链不影响其可见性
      expect(find.text('文本分析'), findsOneWidget);
      expect(find.text('建议生成'), findsOneWidget);
      expect(find.text('归因'), findsOneWidget);
    });

    testWidgets('D2 无 focus_reason：链退化为原 4 步，不出现归因', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 3,
            syndromes: threeSyndromes,
            suggestedActions: actions,
            confidence: 0.85,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();

      expect(find.text('4 步'), findsOneWidget);
      expect(find.text('归因'), findsNothing, reason: '数据缺失不得编造归因');
    });

    testWidgets('D3 空串 / 纯空白 focus_reason 视同缺失', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 0,
            syndromes: [],
            suggestedActions: [],
            confidence: 0.2,
            focusReason: '   ',
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();

      expect(find.text('4 步'), findsOneWidget);
      expect(find.text('归因'), findsNothing);
    });

    testWidgets('D4 超长 focus_reason 截断到 160 字 + 省略号', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final long = '甲' * 200;
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 1,
            syndromes: const [
              DiagnosisSyndromeCard(
                syndromeId: 'P001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: const ['改一处'],
            confidence: 0.5,
            focusReason: long,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断依据'));
      await tester.pumpAndSettle();

      expect(find.text('归因'), findsOneWidget);
      expect(find.text('${'甲' * 160}…'), findsOneWidget);
    });
  });

  // ── 批次 N10：症候教学解释（syndromes[].explanation 接线）──
  group('批次 N10：症候教学解释「为什么」行', () {
    testWidgets('N10-1 有 explanation：展开卡片后每症候块直接显示（无需二次点击）', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 2,
            syndromes: const [
              DiagnosisSyndromeCard(
                syndromeId: 'P021',
                name: '画面感缺失',
                severity: 'L2',
                evidenceCount: 1,
                explanation: '全段五句均为概括性叙述，没有一个具体可感的细节',
              ),
              DiagnosisSyndromeCard(
                syndromeId: 'P001',
                name: '情绪标签化',
                severity: 'L1',
                evidenceCount: 2,
                explanation: '用评价性结论直接告诉读者感受，没有让读者自己产生这个判断',
              ),
            ],
            suggestedActions: const ['改一处'],
            confidence: 0.85,
            focusReason: '本轮先处理画面感',
          ),
        ),
      );

      // 批次 N10 前该字段从未进入卡片 payload，故恒不可见；现展开卡片即见
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('为什么：'), findsNWidgets(2), reason: '每条症候各一行「为什么」');
      expect(find.textContaining('全段五句均为概括性叙述'), findsOneWidget);
      expect(find.textContaining('用评价性结论直接告诉读者感受'), findsOneWidget);
    });

    testWidgets('N10-2 无 explanation（旧卡片 JSON）→ 不渲染该行，不编造', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 1,
            syndromes: const [
              DiagnosisSyndromeCard(
                syndromeId: 'P001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: const [],
            confidence: 0.5,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('为什么：'), findsNothing, reason: '数据缺失不得编造理由');
      // 同块内其他内容不受影响
      expect(find.text('证据：'), findsOneWidget);
    });

    testWidgets('N10-3 空串 / 纯空白 explanation 视同缺失', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 1,
            syndromes: const [
              DiagnosisSyndromeCard(
                syndromeId: 'P001',
                name: '情绪标签化',
                severity: 'L2',
                evidenceCount: 1,
                explanation: '   ',
              ),
            ],
            suggestedActions: const [],
            confidence: 0.5,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('为什么：'), findsNothing);
    });
  });

  // ── 批次 N11：「为什么」行视觉提档（独立验证带出的负向观察）──
  // 原状：正文 = caption（12px + textSecondary），与同块「证据」正文
  // **同级同色** ⇒ 长卡片里易被当作辅助说明略过。本组把「提档」变成可执行断言，
  // 防止后人一次无意的样式回收又把该行压回辅助层。
  group('批次 N11：「为什么」行视觉提档', () {
    testWidgets('N11-1 正文与标签同档 13px + textDeep，且严于同块「证据」正文', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrap(
          DiagnosisCard(
            syndromeCount: 1,
            syndromes: const [
              DiagnosisSyndromeCard(
                syndromeId: 'P021',
                name: '画面感缺失',
                severity: 'L2',
                evidenceCount: 0, // 走「（无证据列表）」分支 = 同块参照物
                explanation: '全段五句均为概括性叙述，没有一个具体可感的细节',
              ),
            ],
            suggestedActions: const [],
            confidence: 0.8,
          ),
        ),
      );

      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      final label = tester.widget<Text>(find.text('为什么：'));
      final body = tester.widget<Text>(find.textContaining('全段五句均为概括性叙述'));
      final evidenceBody = tester.widget<Text>(find.text('（无证据列表）'));

      // 提档后的档位：13px（本卡片既有次级档：header meta / 改写建议 / 13px 散文行）
      expect(label.style?.fontSize, 13, reason: '标签随正文同档，避免标签小于正文');
      expect(body.style?.fontSize, 13, reason: '正文提档到 13px');
      // 深青：整行读作一个「教学解释」单元，与灰色证据行靠色相区分
      // （色相差比 1px 字号差更抗弱视/弱光）
      expect(label.style?.color, AppColors.textDeep);
      expect(body.style?.color, AppColors.textDeep);
      // 唯一的整段散文行：给足行高
      expect(body.style?.height, 1.5, reason: '多行散文需 1.5 行高');

      // ★ 本组真正要锁定的**关系**（而非某个具体值）：
      //   提档后的「为什么」必须严格严于同块「证据」正文。
      expect(
        body.style!.fontSize!,
        greaterThan(evidenceBody.style!.fontSize!),
        reason: '「为什么」必须比「证据」正文更大，否则又会被略过',
      );
      expect(
        evidenceBody.style!.color,
        isNot(AppColors.textDeep),
        reason: '参照物应仍是灰色系；两者同色即层级塌陷',
      );
    });
  });

  // ── 批次 D-B：payload 往返（focusReason 序列化）──
  group('DiagnosisResultCardPayload focusReason 往返', () {
    test('D5 toJson 含 focusReason / fromJson 读回', () {
      const p = DiagnosisResultCardPayload(
        syndromeCount: 1,
        syndromes: [],
        suggestedActions: ['a'],
        confidence: 0.7,
        focusReason: '先处理 P001 因为它是连锁起点',
        diagnosisId: 'm1',
      );
      expect(p.toJson()['focusReason'], '先处理 P001 因为它是连锁起点');
      final back = DiagnosisResultCardPayload.fromJson(p.toJson());
      expect(back.focusReason, '先处理 P001 因为它是连锁起点');
      expect(back.syndromeCount, 1);
      expect(back.suggestedActions, ['a']);
      expect(back.confidence, 0.7);
      expect(back.diagnosisId, 'm1');
    });

    test('D6 focusReason 为空/null 时 toJson 省略该键，fromJson 得 null', () {
      const p1 = DiagnosisResultCardPayload(
        syndromeCount: 0,
        syndromes: [],
        suggestedActions: [],
        confidence: 0.0,
        diagnosisId: 'm2',
      );
      expect(p1.toJson().containsKey('focusReason'), isFalse);

      const p2 = DiagnosisResultCardPayload(
        syndromeCount: 0,
        syndromes: [],
        suggestedActions: [],
        confidence: 0.0,
        focusReason: '',
        diagnosisId: 'm3',
      );
      expect(p2.toJson().containsKey('focusReason'), isFalse);
      // 注：drift（expressions/null_check.dart）与 matcher 都导出 isNull，
      // 本文件两者均 import，故 matcher 侧用具名前缀消歧。
      expect(
        DiagnosisResultCardPayload.fromJson(const {
          'focusReason': '',
        }).focusReason,
        matcher.isNull,
        reason: '空串在 fromJson 归一为 null',
      );
      expect(
        DiagnosisResultCardPayload.fromJson(const {
          'focusReason': 123,
        }).focusReason,
        matcher.isNull,
        reason: '非字符串类型降级为 null，不抛',
      );
    });
  });

  // ── 批次 N10：payload 往返（DiagnosisSyndromeCard.explanation）──
  group('批次 N10：DiagnosisSyndromeCard explanation 往返', () {
    test('N10-4 toJson 含 explanation / fromJson 读回', () {
      const card = DiagnosisSyndromeCard(
        syndromeId: 'P021',
        name: '画面感缺失',
        severity: 'L2',
        evidenceCount: 1,
        evidence: ['午后'],
        explanation: '全段五句均为概括性叙述，没有一个具体可感的细节',
      );
      expect(card.toJson()['explanation'], '全段五句均为概括性叙述，没有一个具体可感的细节');

      final back = DiagnosisSyndromeCard.fromJson(card.toJson());
      expect(back.explanation, '全段五句均为概括性叙述，没有一个具体可感的细节');
      expect(back.name, '画面感缺失');
      expect(back.evidence, ['午后']);
      expect(back.evidenceCount, 1);
    });

    test('N10-5 缺失 / 空串 / 非字符串 → null，且 toJson 省略该键（旧卡片兼容）', () {
      const noWhy = DiagnosisSyndromeCard(
        syndromeId: 'P001',
        name: '情绪标签化',
        severity: 'L1',
        evidenceCount: 1,
      );
      expect(noWhy.toJson().containsKey('explanation'), isFalse);
      expect(
        DiagnosisSyndromeCard.fromJson(noWhy.toJson()).explanation,
        matcher.isNull,
      );

      const blank = DiagnosisSyndromeCard(
        syndromeId: 'P001',
        name: '情绪标签化',
        severity: 'L1',
        evidenceCount: 1,
        explanation: '',
      );
      expect(blank.toJson().containsKey('explanation'), isFalse);
      expect(
        DiagnosisSyndromeCard.fromJson(const {'explanation': ''}).explanation,
        matcher.isNull,
        reason: '空串在 fromJson 归一为 null',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {'explanation': 123}).explanation,
        matcher.isNull,
        reason: '非字符串类型降级为 null，不抛',
      );
    });
  });

  // ── 批次 A：第 N 次出现角标 + 较上次好转/加重提示 ──
  group('批次 A：跨轮次历史引用（角标 + 趋势行）', () {
    late AppDatabase db;
    late ProviderContainer container;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      sessionId = await SessionRepository(db).createBlankSession();
    });

    tearDown(() {
      container.dispose();
      db.close();
    });

    /// 直接 insert 一条诊断记录（同症候单条，制造跨轮次历史）
    Future<void> seedDiagnosis(String severity, int index) async {
      final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000 + index;
      await db
          .into(db.diagnosisResults)
          .insert(
            DiagnosisResultsCompanion.insert(
              id: generateUuid(),
              sessionId: sessionId,
              messageId: 'msg-${generateUuid()}',
              syndromes: Value(
                jsonEncode([
                  {
                    'syndrome_id': 'S001',
                    'name': '情绪标签化',
                    'severity': severity,
                    'evidence': ['例${index + 1}'],
                  },
                ]),
              ),
              suggestedActions: const Value('[]'),
              confidence: const Value(0.8),
              timestamp: Value(ts),
            ),
          );
    }

    Widget wrapWithSession(Widget child) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: child)),
    );

    DiagnosisCard cardWithSession() => DiagnosisCard(
      syndromeCount: 1,
      syndromes: const [
        DiagnosisSyndromeCard(
          syndromeId: 'S001',
          name: '情绪标签化',
          severity: 'L2',
          evidenceCount: 2,
        ),
      ],
      suggestedActions: const [],
      confidence: 0.8,
      sessionId: sessionId,
    );

    testWidgets('A1 出现 2 次 → 标签行 chip 显示 ×2 角标', (tester) async {
      await seedDiagnosis('L3', 0);
      await seedDiagnosis('L2', 1);

      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();

      expect(find.text('×2'), findsOneWidget);
      // 首次出现的症候不显示角标（无历史数据时）
      expect(find.text('×1'), findsNothing);
    });

    testWidgets('A2 首现（仅 1 条历史）→ 不显示角标', (tester) async {
      await seedDiagnosis('L2', 0);

      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('×'), findsNothing);
    });

    testWidgets('A3 趋势好转（L3→L2）→ 详情块显示「较上次诊断好转」', (tester) async {
      await seedDiagnosis('L3', 0);
      await seedDiagnosis('L2', 1);

      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('较上次诊断好转'), findsOneWidget);
      expect(find.text('较上次诊断加重'), findsNothing);
    });

    testWidgets('A4 趋势加重（L1→L2）→ 详情块显示「较上次诊断加重」', (tester) async {
      await seedDiagnosis('L1', 0);
      await seedDiagnosis('L2', 1);

      await tester.pumpWidget(
        wrapWithSession(SingleChildScrollView(child: cardWithSession())),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();

      expect(find.text('较上次诊断加重'), findsOneWidget);
      expect(find.text('较上次诊断好转'), findsNothing);
    });
  });

  // ───────────────────────────────────────────────────────────
  // W-49：诊断话语三字段上产品面（C1–C3 / C5）
  // 落点口径见 T-20261020-01 §三：readerImpact 在症候块「为什么」之后、
  // rootCauseAnalysis 在「归因」之后「诊断依据」之前、feedbackSummary 在
  // 「读者层提示」之前。
  // ───────────────────────────────────────────────────────────
  group('W-49 诊断话语接线', () {
    const talkSyndromes = [
      DiagnosisSyndromeCard(
        syndromeId: 'P002',
        name: '信息倾泻',
        severity: 'L2',
        evidenceCount: 1,
        explanation: '开篇连续三段交代设定',
        readerImpact: '读者会失去画面感，只剩概念堆叠',
      ),
    ];

    testWidgets('C1 三字段非空：标签与正文均可见（展开即见，不需二次点击）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: talkSyndromes,
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
            rootCauseAnalysis: '开篇把世界观一次性交代，缺少动作承载',
            feedbackSummary: '本轮主要是信息密度问题',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('根因'), findsOneWidget);
      expect(find.textContaining('缺少动作承载'), findsOneWidget);
      expect(find.text('本轮小结'), findsOneWidget);
      expect(find.textContaining('信息密度问题'), findsOneWidget);
      expect(find.text('预计效果：'), findsOneWidget);
      expect(find.textContaining('失去画面感'), findsOneWidget);
    });

    testWidgets('C2 三字段为 null：三个新标签零命中（空态不占位、不编造）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P002',
                name: '信息倾泻',
                severity: 'L2',
                evidenceCount: 1,
                explanation: '开篇连续三段交代设定',
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
            defaultExpanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('根因'), findsNothing);
      expect(find.text('本轮小结'), findsNothing);
      expect(find.text('预计效果：'), findsNothing);
      // 既有标签仍在（证明不是整体没渲染）
      expect(find.text('为什么：'), findsOneWidget);
    });

    testWidgets('C3 旧 payload（无三个新 key）可正常渲染且不显示新标签', (tester) async {
      // 模拟历史消息：content 里根本没有 root_cause_analysis / feedbackSummary /
      // reader_impact —— 这是线上存量数据的真实形态。
      final legacy = jsonEncode({
        'syndromeCount': 1,
        'syndromes': [
          {
            'syndrome_id': 'P002',
            'name': '信息倾泻',
            'severity': 'L2',
            'evidence_count': 1,
            'explanation': '开篇连续三段交代设定',
          },
        ],
        'suggestedActions': <String>[],
        'confidence': 0.8,
        'diagnosisId': 'legacy-1',
      });

      await tester.pumpWidget(_wrap(DiagnosisCard.fromMessageContent(legacy)));
      await tester.pumpAndSettle();

      // 不抛、header 正常
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('1 个问题'), findsOneWidget);

      // 展开后三个新标签仍不存在
      await tester.tap(find.text('本次诊断'));
      await tester.pumpAndSettle();
      expect(find.text('根因'), findsNothing);
      expect(find.text('本轮小结'), findsNothing);
      expect(find.text('预计效果：'), findsNothing);
    });

    testWidgets('C5 三个新标签与既有标签两两不同（防止后续被改成同名词）', (tester) async {
      // 标签常量在私有 _CardText 内，测试侧取渲染字面量核对；
      // 任一重复都会让学员无法分辨哪句是哪个语义。
      const labels = ['预计效果：', '根因', '本轮小结', '为什么：', '证据：', '归因', '作用：'];
      expect(
        labels.toSet().length,
        labels.length,
        reason: '诊断卡标签必须两两不同：$labels',
      );
    });
  });

  // ───────────────────────────────────────────────────────────
  // T-20261021-01 诊断卡接线第二批：干预价值徽标 + 形态行
  // 落点口径见 .ai/tasks/backlog/T-20261021-01.md §三：
  //   iv 徽标 —— 标签行 chip 内、severity 标签之后（与教学状态徽标同排）；
  //   形态行 —— 症候块「为什么」之后、「对读者」之前。
  // 验收可机器复算：S1 守卫 check_surface_visibility.py 读数
  //   「19 贯通 + 4 豁免」⇒「23 全通」（nextFocus 归 T-20261021-04）。
  // ───────────────────────────────────────────────────────────
  group('T-20261021-01 诊断卡接线第二批', () {
    DiagnosisCard cardWith({
      String? interventionValue,
      int? formFactCount,
      String? formStructure,
      bool expanded = false,
    }) {
      return DiagnosisCard(
        syndromeCount: 1,
        syndromes: [
          DiagnosisSyndromeCard(
            syndromeId: 'P002',
            name: '信息倾泻',
            severity: 'L2',
            evidenceCount: 1,
            explanation: '开篇连续三段交代设定',
            interventionValue: interventionValue,
            formFactCount: formFactCount,
            formStructure: formStructure,
          ),
        ],
        suggestedActions: const [],
        confidence: 0.8,
        defaultExpanded: expanded,
      );
    }

    testWidgets('C1a iv=high ⇒ 「值得练」徽标可见（收起态即见，不需展开）', (tester) async {
      await tester.pumpWidget(_wrap(cardWith(interventionValue: 'high')));
      await tester.pumpAndSettle();
      expect(find.text('值得练'), findsOneWidget);
    });

    testWidgets('C1b iv=medium ⇒ 「可练」徽标可见', (tester) async {
      await tester.pumpWidget(_wrap(cardWith(interventionValue: 'medium')));
      await tester.pumpAndSettle();
      expect(find.text('可练'), findsOneWidget);
      expect(find.text('值得练'), findsNothing);
    });

    testWidgets('C2 iv=low ⇒ 两个徽标零命中（low 不渲染；芯片仍在，证明非整体未渲染）', (tester) async {
      await tester.pumpWidget(_wrap(cardWith(interventionValue: 'low')));
      await tester.pumpAndSettle();
      expect(find.text('值得练'), findsNothing);
      expect(find.text('可练'), findsNothing);
      // 控制断言用 severity 标签（只属于标签行芯片；症候块不渲染 severity
      // 文本，且收起态子节点虽在树内也不含它）⇒ 证明芯片确实渲染了。
      expect(find.text('中等'), findsOneWidget);
    });

    testWidgets('C3 形态两字段齐备 ⇒ 「形态：」+ 中文结构名 + 事实条数均可见', (tester) async {
      await tester.pumpWidget(
        _wrap(
          cardWith(
            formFactCount: 3,
            formStructure: 'expository',
            expanded: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('形态：'), findsOneWidget);
      expect(find.textContaining('论文式'), findsOneWidget);
      expect(find.textContaining('3 条成段事实'), findsOneWidget);
    });

    testWidgets('C4a 只给 form_fact_count（无 form_structure）⇒ 「形态：」零命中', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(cardWith(formFactCount: 3, expanded: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('形态：'), findsNothing);
      // 既有行仍在（证明不是整体没渲染）
      expect(find.text('为什么：'), findsOneWidget);
    });

    testWidgets('C4b 只给 form_structure（无 form_fact_count）⇒ 「形态：」零命中', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(cardWith(formStructure: 'narrative', expanded: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('形态：'), findsNothing);
    });

    testWidgets('C5 新标签与既有 7 标签两两不同（防后续被改成同名词）', (tester) async {
      // 卡 §三规则 2 点名的既有 7 个：为什么：/证据：/预计效果：/归因/根因/
      // 本轮小结/暂时无法判断（徽标）。本批新增 3 个：形态：/值得练/可练。
      const labels = [
        '为什么：',
        '证据：',
        '预计效果：',
        '归因',
        '根因',
        '本轮小结',
        '暂时无法判断',
        '改写建议',
        '形态：',
        '值得练',
        '可练',
        '作用：',
      ];
      expect(
        labels.toSet().length,
        labels.length,
        reason: '诊断卡标签必须两两不同：$labels',
      );
    });

    testWidgets('C7 iv 徽标与 severity 标签视觉可区分（色值 + 徽标形态双判据）', (tester) async {
      // L2 症候 + iv=high：徽标与 severity 标签同排（卡 §五.5 小屏挤压关注点）
      await tester.pumpWidget(_wrap(cardWith(interventionValue: 'high')));
      await tester.pumpAndSettle();

      // ① 色值判据：徽标色 = success（正向绿），不在三档 severity 矿物色
      //    集合内，且与同排 severity 标签（L2=中等）不同色。
      final ivColor = tester.widget<Text>(find.text('值得练')).style?.color;
      expect(ivColor, AppColors.success, reason: 'iv 徽标用正向色 success');
      expect(ivColor, isNot(AppColors.l1Text));
      expect(ivColor, isNot(AppColors.l2Text));
      expect(ivColor, isNot(AppColors.l3Text));
      expect(
        ivColor,
        isNot(tester.widget<Text>(find.text('中等')).style?.color),
        reason: '与同排 severity 标签不同色',
      );

      // ② 形态判据：iv 徽标是「12% alpha 底的小 Container + 10px 文本」，
      //    severity 标签是芯片内裸文本（11px、无徽标底）⇒ 不同形。
      final badgeContainer = find.ancestor(
        of: find.text('值得练'),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              (w.decoration as BoxDecoration?)?.color ==
                  AppColors.success.withValues(alpha: 0.12),
        ),
      );
      expect(badgeContainer, findsOneWidget);
      expect(tester.widget<Text>(find.text('值得练')).style?.fontSize, 10);
      expect(tester.widget<Text>(find.text('中等')).style?.fontSize, 11);
    });

    test('A3 形态两字段 toJson→fromJson 字段级相等（含空值用例）', () {
      const full = DiagnosisSyndromeCard(
        syndromeId: 'P002',
        name: '信息倾泻',
        severity: 'L2',
        evidenceCount: 1,
        formFactCount: 3,
        formStructure: 'expository',
      );
      final back = DiagnosisSyndromeCard.fromJson(full.toJson());
      expect(back.formFactCount, 3);
      expect(back.formStructure, 'expository');
      // 其余字段不因新增字段丢失
      expect(back.syndromeId, 'P002');
      expect(back.name, '信息倾泻');

      // 空值用例：不落 key ⇒ 读回 null（不变成 0 / 空串）
      const empty = DiagnosisSyndromeCard(
        syndromeId: 'P002',
        name: '信息倾泻',
        severity: 'L2',
        evidenceCount: 1,
      );
      expect(empty.toJson().containsKey('form_fact_count'), isFalse);
      expect(empty.toJson().containsKey('form_structure'), isFalse);
      final back2 = DiagnosisSyndromeCard.fromJson(empty.toJson());
      expect(back2.formFactCount, matcher.isNull, reason: '空值读回 null，不变 0');
      expect(back2.formStructure, matcher.isNull, reason: '空值读回 null，不变空串');
    });

    test('A5 非法形态值归一为 null 且不抛（负数 / 非数值 / 越界枚举）', () {
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_fact_count': -1,
        }).formFactCount,
        matcher.isNull,
        reason: '负数按缺失处理',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_fact_count': 'abc',
        }).formFactCount,
        matcher.isNull,
        reason: '非数值按缺失处理',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_fact_count': 3.0,
        }).formFactCount,
        3,
        reason: 'num→int 容差（JSON 里 3.0 读成 double 属正常）',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_fact_count': 0,
        }).formFactCount,
        0,
        reason: '0 是合法值（非负整数），不按缺失处理',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_structure': 'abc',
        }).formStructure,
        matcher.isNull,
        reason: '越界枚举按缺失处理',
      );
      expect(
        DiagnosisSyndromeCard.fromJson(const {
          'form_structure': 'EXPOSITORY',
        }).formStructure,
        matcher.isNull,
        reason: '大小写不容错（不静默纠偏）',
      );
    });

    test('A2 snake / camel 双写均接受', () {
      final snake = DiagnosisSyndromeCard.fromJson(const {
        'form_fact_count': 2,
        'form_structure': 'narrative',
      });
      expect(snake.formFactCount, 2);
      expect(snake.formStructure, 'narrative');
      final camel = DiagnosisSyndromeCard.fromJson(const {
        'formFactCount': 2,
        'formStructure': 'narrative',
      });
      expect(camel.formFactCount, 2);
      expect(camel.formStructure, 'narrative');
    });
  });

  // ───────────────────────────────────────────────────────────
  // T-20261105-03：nextFocus 呈现侧（三级贯通的最末一级）
  //
  // 真源（现场重取）：
  //   widget 字段   `lib/widgets/diagnosis_card.dart:179`（`:197` ctor 参数）
  //   JSON 通道     `:226` `nextFocus: payload.nextFocus`（fromMessageContent）
  //   标签常量      `:106` `_CardText.nextFocusLabel = '下一步重点：'`
  //   有效读点      `:642-647` getter `_nextFocusLine`，宿主 = `widget`
  //   渲染位        `:522-526` 展开区尾部，位于「本轮小结」之前
  //   DTO 往返      `message_card_service.dart:139`（fromJson snake/camel 双读）/ `:173`（toJson 只落 `next_focus`）
  //
  // 断言口径（不用 byType 计数，全部落在**渲染文本**上）：
  //   缺席断言一律用 `textContaining('下一步重点：')` —— 子串否定而非等值否定
  //   （等值否定在「标签还在、正文换成了别的字段」时不红，见
  //    flutter-widget-test-false-green ⑦）。每条缺席断言前都有阳性对照。
  //
  // 负向实测（每条变异只改一处、只在行级；原预判保留，实测差异已标注）：
  //   ③ `_nextFocusLine` 的 `widget.nextFocus?.trim()` → `widget.focusReason?.trim()`
  //      原预判「C2/C3/C4/C5/C6 红，C1 绿」⇒ **实测命中 5/5**，
  //      **另有 1 条预判外转红**：既有 `批次 D-B D1 有 focus_reason：归因随卡片展开即可见`
  //      —— 机制：该变异让同一段 focusReason 文本在卡片里渲染**两次**，
  //      而 D1 用的是 `findsOneWidget` ⇒ 撞「Found 2 widgets」。
  //      ⇒ 这条属**覆盖重叠**，不得当「D1 也在守 nextFocus」的反证据。
  //   ③b 同一读点 → 常量串 `'变异体下步焦点'`（排除上面的同串碰撞）⇒ 实测
  //      C2/C3/C4/C5/C6 红（5/5 命中），**预判外转红 1 条**：既有
  //      `G-3 多组症候…组分隔块就位` —— 机制是 **RenderFlex overflow 7.0px**
  //      （默认 800×600 视口 + 那套多组卡片夹具，多一行即越界），属布局伪红，
  //      与 nextFocus 语义无关；同时说明该类大卡片形状在测试视口下余量已很薄。
  //   ④ toJson 键名 `next_focus` → `nextFocusKey` ⇒ **实测**恰好 C1/C6 红，C2–C5 绿。
  // ───────────────────────────────────────────────────────────
  group('T-20261105-03 下一步重点接线', () {
    DiagnosisCard cardWith({
      String? nextFocus,
      String? focusReason,
      String? feedbackSummary,
    }) {
      return DiagnosisCard(
        syndromeCount: 1,
        syndromes: const [
          DiagnosisSyndromeCard(
            syndromeId: 'P002',
            name: '信息倾泻',
            severity: 'L2',
            evidenceCount: 1,
            explanation: '开篇连续三段交代设定',
          ),
        ],
        suggestedActions: const [],
        confidence: 0.8,
        defaultExpanded: true,
        nextFocus: nextFocus,
        focusReason: focusReason,
        feedbackSummary: feedbackSummary,
      );
    }

    test('C1 DTO 往返：next_focus 逐字一致；空串不落 key（往返稳定）', () {
      const sentence = '下一轮把第三段的两句对话拆开，删掉中间那句解释性独白';
      final payload = DiagnosisResultCardPayload(
        syndromeCount: 0,
        syndromes: const [],
        suggestedActions: const [],
        confidence: 0.8,
        diagnosisId: 'msg-1',
        nextFocus: sentence,
      );
      final json = payload.toJson();
      expect(
        json['next_focus'],
        sentence,
        reason: 'toJson 键名必须是 snake（与生产消息 JSON 存量口径一致）；改名/漏写 ⇒ 红',
      );
      expect(
        DiagnosisResultCardPayload.fromJson(json).nextFocus,
        sentence,
        reason: '往返逐字一致（防 trim / 截断）',
      );

      // 空串：不落 key，读回为 null（与 focusReason 同款往返约定）
      final empty = DiagnosisResultCardPayload(
        syndromeCount: 0,
        syndromes: const [],
        suggestedActions: const [],
        confidence: 0.8,
        diagnosisId: 'msg-2',
        nextFocus: '',
      );
      expect(empty.toJson().containsKey('next_focus'), isFalse);
      expect(
        DiagnosisResultCardPayload.fromJson(empty.toJson()).nextFocus,
        matcher.isNull,
      );

      // camel 写法的存量/手工 JSON 也认（同 rootCauseAnalysis 宽容口径）
      expect(
        DiagnosisResultCardPayload.fromJson({
          'syndromeCount': 0,
          'syndromes': const <Map<String, dynamic>>[],
          'suggestedActions': const <String>[],
          'confidence': 0.8,
          'diagnosisId': 'msg-3',
          'nextFocus': 'camel 写法',
        }).nextFocus,
        'camel 写法',
      );
    });

    testWidgets('C2 非空 ⇒ 「下一步重点：」行与正文逐字可见，且排在「本轮小结」之前', (tester) async {
      const sentence = '下一轮把第三段的两句对话拆开';
      await tester.pumpWidget(
        _wrap(
          cardWith(
            nextFocus: sentence,
            focusReason: '本轮焦点选在信息密度上',
            // 「本轮小结」同为尾部槽位 ⇒ 给值才有位置锚点可比较
            feedbackSummary: '本轮主要是信息密度问题',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 阳性对照：卡片与展开区确实渲染了（否则下面的断言没有意义）
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.textContaining('开篇连续三段交代设定'), findsOneWidget);
      // 位置锚点必须在场，否则 indexOf 返回 -1，顺序断言会变成假判据
      expect(find.text('本轮小结'), findsOneWidget);

      // ★ 断言落点是**渲染出的文本**，不是 widget 类型
      final line = find.text('下一步重点：$sentence');
      expect(
        line,
        findsOneWidget,
        reason:
            '标签 + 正文必须逐字出现在同一个 Text 里'
            '（标签被改字 / 正文被改写 / 该行未渲染 ⇒ 红）',
      );

      // 位置口径：位于「本轮小结」之前（先给下步焦点，再收束）
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .whereType<String>()
          .toList();
      expect(
        texts.indexOf('下一步重点：$sentence'),
        lessThan(texts.indexOf('本轮小结')),
        reason: '顺序被挪到「本轮小结」之后 ⇒ 红',
      );
    });

    testWidgets('C3 nextFocus=null ⇒ 该行零命中（阳性对照证明卡片渲染了）', (tester) async {
      await tester.pumpWidget(_wrap(cardWith(focusReason: '本轮焦点选在信息密度上')));
      await tester.pumpAndSettle();

      // 阳性对照：卡片渲染 + 「归因」块在（证明展开区真的构建了）
      expect(find.text('本次诊断'), findsOneWidget);
      expect(find.text('归因'), findsOneWidget);
      expect(
        find.textContaining('下一步重点：'),
        findsNothing,
        reason:
            'null 时不得渲染该行；用子串否定 —— 若实现改读别的字段'
            '（标签在、正文串了），等值否定不会红，本条会',
      );
    });

    testWidgets('C4 空串 / 纯空白 ⇒ 该行零命中（不占位、不渲染空标签）', (tester) async {
      for (final blank in const ['', '   ', '\n\t ']) {
        await tester.pumpWidget(
          _wrap(cardWith(nextFocus: blank, focusReason: '本轮焦点选在信息密度上')),
        );
        await tester.pumpAndSettle();

        // 阳性对照：卡片与「归因」在
        expect(find.text('本次诊断'), findsOneWidget);
        expect(find.text('归因'), findsOneWidget);
        expect(
          find.textContaining('下一步重点：'),
          findsNothing,
          reason: '空白串（$blank）必须归一为「不渲染」，否则会渲染出光秃秃的标签',
        );
      }
    });

    testWidgets('C5 160 字边界：恰好 160 不省略，161 截断为前 160 + 省略号', (tester) async {
      const ch = '长'; // 单字，按 codeUnit 重复构造定长串

      // 恰好 160 字 ⇒ 原样，无省略号
      final exact = ch * 160;
      expect(exact.length, 160);
      await tester.pumpWidget(_wrap(cardWith(nextFocus: exact)));
      await tester.pumpAndSettle();
      expect(find.text('下一步重点：$exact'), findsOneWidget);
      expect(
        find.text('下一步重点：$exact…'),
        findsNothing,
        reason: '160 字不该被截断（判据写成 `< 160` ⇒ 此处红）',
      );

      // 161 字 ⇒ 前 160 + `…`
      final over = ch * 161;
      expect(over.length, 161);
      await tester.pumpWidget(_wrap(cardWith(nextFocus: over)));
      await tester.pumpAndSettle();
      expect(
        find.text('下一步重点：${ch * 160}…'),
        findsOneWidget,
        reason: '截断口径同 _focusReasonText：保留前 160 字加省略号（不改写）',
      );
      expect(
        find.text('下一步重点：$over'),
        findsNothing,
        reason: '超长原文整句不得整段渲染（撑爆一行）',
      );
    });

    testWidgets('C6 消息通道（fromMessageContent）：content 里的 next_focus 能渲染出来', (
      tester,
    ) async {
      // 这条走的是生产路径：DB 里的 Message.content（JSON 字符串）
      // → DiagnosisResultCardPayload.fromJson → DiagnosisCard.fromMessageContent
      // ⇒ 证明「键名 / 接线 / 有效读点」三者串起来是通的，不只是直接构造 widget。
      const sentence = '下一轮把第三段的两句对话拆开';
      final content = jsonEncode(
        DiagnosisResultCardPayload(
          syndromeCount: 1,
          syndromes: const [
            DiagnosisSyndromeCard(
              syndromeId: 'P002',
              name: '信息倾泻',
              severity: 'L2',
              evidenceCount: 1,
              explanation: '开篇连续三段交代设定',
            ),
          ],
          suggestedActions: const [],
          confidence: 0.8,
          diagnosisId: 'msg-c6',
          nextFocus: sentence,
        ).toJson(),
      );

      await tester.pumpWidget(_wrap(DiagnosisCard.fromMessageContent(content)));
      await tester.pumpAndSettle();

      expect(find.text('本次诊断'), findsOneWidget);
      await tester.tap(find.text('本次诊断')); // fromMessageContent 默认收起
      await tester.pumpAndSettle();
      expect(
        find.text('下一步重点：$sentence'),
        findsOneWidget,
        reason:
            'fromMessageContent 漏传 nextFocus（:226）或 toJson 漏写 key ⇒ 红 —— '
            '这条是 L2 卡片 payload → L3 呈现之间的接线判据',
      );
    });
  });

  // ───────────────────────────────────────────────────────────
  // T-20261110-12 · R-L3-01：作用维徽标（稿A §2.4 判据草案落地）
  // 形态牙：收起态（defaultExpanded: false）chip 行首屏可见 + rect 在卡容器内。
  // 负控 A（移进展开区）/ C（四值外串）为变异验证，不落文件；负控 B 落下方空态用例。
  // ───────────────────────────────────────────────────────────
  group('R-L3-01 作用维徽标（T-20261110-12）', () {
    testWidgets('正向：收起态渲染「作用：情感」且 rect 在卡容器内', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P030',
                name: '声线漂移（role 徽标用例）',
                severity: 'L2',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final badge = find.text('作用：情感');
      expect(badge, findsOneWidget, reason: 'P030 role=情感（R0 裁乙）⇒ 前缀型徽标渲染');
      final cardRect = tester.getRect(find.byType(DiagnosisCard));
      final badgeRect = tester.getRect(badge);
      expect(
        badgeRect.top >= cardRect.top && badgeRect.bottom <= cardRect.bottom,
        isTrue,
        reason: '徽标须在卡容器内（收起态首屏可见，负控 A：移进展开区必红）',
      );
    });

    testWidgets('负控 B：未知症候号反查返 null ⇒ 不渲染徽标（04 空态口径）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const DiagnosisCard(
            syndromeCount: 1,
            syndromes: [
              DiagnosisSyndromeCard(
                syndromeId: 'P999',
                name: '历史号（role 徽标空态用例）',
                severity: 'L1',
                evidenceCount: 1,
              ),
            ],
            suggestedActions: [],
            confidence: 0.8,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('作用：情感'), findsNothing);
      expect(
        find.textContaining('作用：'),
        findsNothing,
        reason: '反查返 null ⇒ 不编造 role（04 空态口径）',
      );
    });
  });

  // ── §4-551：`_resolveChapterId` 写回须自触发重建 ──
  //
  // 为什么单独立组：该缺陷的真实形态是「**隐式依赖**」——`_resolveChapterId`
  // 只赋值不 setState，「确认指认」与 `M2RecallBar` 因此只能靠**其它**异步任务
  // （`_loadTeachingStates` / `_loadTrends` / `_loadHistoryExcluded`）的 setState
  // 顺带刷出来。当前三条任务正常路径都会 setState，所以现象**不显**
  // （2026-11-23 实测：首次展开即「确认指认」可见）；但只要任一条提前 return
  // 或被 catch 吞错，入口就静默消失且**零日志**。
  //
  // ⇒ 判据不能写成「有点击入口」——那在修复前就是绿的（被别的任务带出来），
  //   属于**恒真断言**。本组用「**三条任务全部提前退出**」把顺带路径全部掐断，
  //   只留 `_resolveChapterId` 一条活路，此时入口是否出现**只可能**由它决定。
  //
  //   掐断手法（均无需改产品代码）：
  //     · `_loadTeachingStates` / `_loadTrends` / `_loadHistoryExcluded`
  //       三者在 `sessionId == null` 时**直接 return**（已核源码）——
  //       但本组必须有 sessionId 才能反查章节，故改用下面的「让它们抛错被吞」：
  //       `_loadTrends` 走 `SyndromeTracker.loadSyndromeTrends`、
  //       `_loadHistoryExcluded` 走 `getAllDiagnosisRows`，
  //       二者都 .catch 后静默 ⇒ 无法从外部稳定注入失败。
  //
  //   ⇒ 结论：靠「掐断兄弟任务」也不可行（它们的失败路径都 .catch 静默，
  //     无法从外部稳定注入）。唯一可靠的路子是**反过来的**：不掐断兄弟任务，
  //     而是**让反查更慢**，制造「兄弟任务已 settle、反查刚回」的窗口，
  //     此时界面若还要更新，就**只能**来自 `_resolveChapterId` 自己的 setState。
  //     §4-551-a 用 `_SlowExecutor` 实现（只延迟 sessions 表的 SELECT）。
  group('§4-551 章节反查写回自触发重建', () {
    testWidgets('§4-551-a 反查是唯一存活重建来源时，入口仍须自行出现', (tester) async {
      // 条件：把非 sessions 的 SELECT 全部拒掉 ⇒ 三条兄弟任务
      //      （`_loadTeachingStates` / `_loadTrends` / `_loadHistoryExcluded`）
      //      进入 catch 后**静默退出且不 setState**（已逐条核源码）；
      //      只有 `_resolveChapterId`（查 sessions）能成功。
      // ⇒ 界面若要因为 `_chapterId` 写回而更新，**只可能**来自它自己的 setState。
      //   修复前（只赋值不 setState）⇒ 入口永远不出现 ⇒ 红。
      final gated = _OnlySessionsExecutor(NativeDatabase.memory());
      final slowDb = AppDatabase.forTesting(gated);
      try {
        final msId = await ManuscriptRepository(
          slowDb,
        ).createManuscript(title: '唯一来源用稿');
        final chId = await ChapterRepository(
          slowDb,
        ).createChapter(msId, title: '第一章', content: '正文');
        final sid = await SessionRepository(
          slowDb,
        ).getOrCreateSessionForManuscript(msId, chapterId: chId);
        // teaching_state 缓存若已存在，`_loadTeachingStates` 会走**同步**
        // setState 分支（不查库）⇒ 又多一个重建来源。显式清掉。
        invalidateTeachingStates(sid);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(slowDb)],
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: DiagnosisCard(
                    syndromeCount: 1,
                    syndromes: const [
                      DiagnosisSyndromeCard(
                        syndromeId: 'P001',
                        name: '情绪标签化',
                        severity: 'L2',
                        evidenceCount: 1,
                        explanation: '情绪被直接说出，而非通过动作与场景呈现。',
                      ),
                    ],
                    suggestedActions: const [],
                    confidence: 0.8,
                    sessionId: sid,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          gated.blockedSelects,
          greaterThan(0),
          reason:
              '兄弟任务的 SELECT 必须真的被拒过（`blockedSelects > 0`）；'
              '若为 0，说明它们走了缓存同步分支或根本没查询，'
              '「唯一重建来源」这个前提不成立，判据无意义',
        );

        expect(
          find.text('用自己的话复述根因'),
          findsOneWidget,
          reason:
              '★ §4-551 判据：`_chapterId` 反查成功后必须**自触发重建**。'
              '本条件下三条兄弟任务全被拒、不产生任何重建 ⇒ '
              '入口出现只能源于 `_resolveChapterId` 的 setState。'
              '修复前（只赋值不 setState）此处必红。',
        );
      } finally {
        await slowDb.close();
      }
    });
  });
}
