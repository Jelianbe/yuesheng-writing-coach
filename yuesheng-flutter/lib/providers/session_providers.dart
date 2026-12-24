// ─────────────────────────────────────────────────────────────
// session_providers — session bootstrap 状态迁移到 Riverpod
//
// 设计背景：
//   原 ChatPage 用 setState 管理 sessionId/showOnboarding/initialized/initError，
//   导致状态管理与 Riverpod 双轨制。方案2 将 bootstrap 状态迁移到 Provider，
//   ChatPage 改为 ConsumerWidget。
//
// 状态结构（用户确认：单个 record；ADR-C122 问卷退役后仅存 sessionId）：
//   SessionBootstrapState = ({String sessionId})
//
// Provider 类型（用户确认：AsyncNotifierProvider）：
//   - 支持 onboarding 完成后调 refresh() 重新执行 bootstrap
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/volume_repository.dart';
import '../data/repositories/character_fact_repository.dart';
import '../data/repositories/event_fact_repository.dart';
import '../data/repositories/outline_repository.dart';
import '../data/repositories/reference_repository.dart';
import '../data/repositories/subplot_fact_repository.dart';
import '../data/repositories/world_fact_repository.dart';
import '../data/repositories/setting_entry_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/editor_observation_repository.dart';
import '../data/repositories/error_log_repository.dart';
import '../data/repositories/manuscript_repository.dart';
import '../services/llm_config_resolver.dart';
import '../services/llm_config_storage.dart';
import '../data/repositories/session_repository.dart';
import '../data/repositories/student_model_repository.dart';
import '../data/repositories/teacher_suggestion_repository.dart';
import '../data/repositories/training_result_repository.dart';
import '../data/repositories/teaching_state_repository.dart';
import 'observation_backfill_signal.dart';
import '../services/chat_service.dart';
import '../services/error_handler.dart';
import '../services/cross_piece_review_gate.dart';
import '../services/diagnosis_committer.dart';
import '../services/diagnosis_flow_handler.dart';
import '../services/diagnosis_service.dart';
import '../services/last_session_storage.dart';
import '../services/llm_call_log_sink.dart';
import '../services/llm_client.dart';
import '../services/message_injector.dart';
import '../services/merge_convergence.dart';
import '../services/onboarding_service.dart';
import '../services/realtime_observation_service.dart';
import 'app_providers.dart';
import 'capability_providers.dart';
import 'fact_batch_providers.dart';

/// Session bootstrap 状态（record）
///
/// 包含 sessionId（取或建）。ADR-C122：问卷退役，shouldShowOnboarding
/// 判定链路（BootstrapService）整体移除；纯新手模式入口在「➕」，可重复进入。
typedef SessionBootstrapState = ({String sessionId});

/// 上次会话 ID 存储 Provider（批次 50：会话恢复对齐 RN）
///
/// 生产用 flutter_secure_storage；测试 override 注入内存 fake，
/// 避免触碰平台通道
final lastSessionStorageProvider = Provider<LastSessionStorage>((ref) {
  return SecureLastSessionStorage();
});

/// OnboardingService Provider
///
/// 纯新手模式落库（submitOnboarding），复用问卷同款三步状态迁移；
/// 完成后触发 sessionBootstrapProvider.refresh()（ADR-C122）。
final onboardingServiceProvider = Provider<OnboardingService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return OnboardingService(
    studentModelRepo: StudentModelRepository(db),
    stateRepo: TeachingStateRepository(db),
    appStateRepo: AppStateRepository(db),
  );
});

/// 会话消息仓储 Provider（T-20261208-06：摘要卡「再观察一次」回读消息行用）。
final sessionRepositoryProvider = Provider<SessionRepository>((ref) {
  return SessionRepository(ref.watch(appDatabaseProvider));
});

/// 诊断服务 Provider（D5-B：诊断卡片确认/质疑闭环）
///
/// DiagnosisService 是诊断状态唯一 Owner（confirm/dispute/unlock）。
/// 供 DiagnosisCard 的确认栏调用；生产用真实 repo，测试可 override。
final diagnosisServiceProvider = Provider<DiagnosisService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return DiagnosisService(
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
  );
});

/// LLM 客户端 Provider（单例）
///
/// ChatService 和 runProgressiveDiagnosis 共用同一实例。
/// ADR-C91：注入多账号 configLoader（默认账号优先 + 旧单键兼容迁移）；
/// 测试不 override 本 provider 时经注入 loader 走真实存储，override 时不受影响。
/// TH 九批：注入落库用量出口 —— 此前缺省走 kSharedLlmUsageMonitor
/// （进程内计数、重启清零、无链路标识）⇒ 「Teacher 是否被调用 / 该轮花了
/// 多少」事后不可查。改为写 error_logs（info 级 / api 类，无 UI 暴露面），
/// 结构化字段在 context JSON。**零业务判据改动**：sink 只读不写决策。
/// T-20261220-04 B4：注入**不再顶掉**进程内累计器 —— `LlmClient` 改走
/// `resolveUsageSink()`，共享累计器恒收一笔、这里注入的落库出口另收同一笔
/// （此前「二选一」导致生产侧累计器永远空转）。
final llmClientProvider = Provider<LlmClient>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return LlmClient(
    null,
    null,
    () => resolveLlmConfig(db),
    null,
    null,
    LlmCallLogSink().call,
  );
});

/// 当前 LLM 配置（多账号优先，旧单键兼容）；null = 免费测试模式
/// （未配置 API Key）。抽为 provider 便于 UI 在调用前判断「是否已配置」，
/// 也便于测试 override（避免触碰 flutter_secure_storage）。
final llmConfigResolvedProvider = FutureProvider<LlmConfigValues?>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  return resolveLlmConfig(db);
});

/// 诊断提交编排器 Provider（ADR-C74 K-1 立项，K-2~K-5 已全部落地）
///
/// 消费方（2026-10-12 D5-B1 实测订正，原文档写「ChatService 内暂不消费」为
/// K-1 期陈旧口径）：本 provider 由 `messageInjectorProvider`（:171）与
/// `diagnosisFlowHandlerProvider` 经 `ref.watch` 消费。ChatService **不再持有**
/// 该字段（原 `_diagnosisCommitter` 已随拆分移除，见 chat_service.dart 历史注记）
/// —— 不是「暂不消费」，是「已改为经 provider 的 DI 装配」。
final diagnosisCommitterProvider = Provider<DiagnosisCommitter>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return DiagnosisCommitter(
    sessionRepo: SessionRepository(db),
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    // 复用 D5-B 已落地的 DiagnosisService provider，与生产侧同一实例
    diagnosisService: ref.watch(diagnosisServiceProvider),
    // ADR-C74 K-2：阶段迁移需读 teaching_history + 重建 EvaluationService
    studentModelRepo: StudentModelRepository(db),
    // ADR-C74 K-4：实体/事实落库辅助需 referenceRepo + chapterRepo
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    genUi: ref.watch(genUiCapabilityProvider),
    material: ref.watch(materialCapabilityProvider),
    teaching: ref.watch(teachingCapabilityProvider),
    diagnosis: ref.watch(diagnosisCapabilityProvider),
    // C78 批次2a：事实 stale 标记需要 AppDatabase（FactStaleService 只用底层库）
    db: db,
    // C123 T3：beginner_level 仲裁读门（显式采集 > LLM 推断）
    appStateRepo: AppStateRepository(db),
    characterFactRepo: CharacterFactRepository(db),
    eventFactRepo: EventFactRepository(db),
    subplotFactRepo: SubplotFactRepository(db),
    outlineRepo: OutlineRepository(db),
  );
});

/// 系统消息注入编排器 Provider（ADR-C74 K-7），仅供 chatServiceProvider 注入。
final messageInjectorProvider = Provider<MessageInjector>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return MessageInjector(
    sessionRepo: SessionRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    // 复用 reference capability provider，与生产侧同一实例
    referenceRepo: ref.watch(referenceCapabilityProvider),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    volumeRepo: VolumeRepository(db),
    // 协议块字符串构造（K-3 已迁 DiagnosisCommitter），通过 DI 复用
    diagnosisCommitter: ref.watch(diagnosisCommitterProvider),
    material: ref.watch(materialCapabilityProvider),
    // X-041c：可选仓储装配，启用对应观察项
    characterFactRepo: CharacterFactRepository(db),
    eventFactRepo: EventFactRepository(db),
    subplotFactRepo: SubplotFactRepository(db),
    outlineRepo: OutlineRepository(db),
    // 批次 E1-b-2：设定层观察项（ADR-C93 Q4：只进 AI 上下文）
    worldFactRepo: WorldFactRepository(db),
    // ADR-C106 A3：「参与诊断」开关接线——此前唯一生产装配点漏传，
    // 用户勾选的自定义设定永不进 AI 上下文（UI 撒谎）。
    settingEntryRepo: SettingEntryRepository(db),
    trainingResultRepo: TrainingResultRepository(db),
  );
});

/// 诊断流编排器 Provider（ADR-C74 K-9）
///
/// sendMessage 主流程中 4 个诊断链路方法的独立持有者（详见
/// lib/services/diagnosis_flow_handler.dart）。仅供 chatServiceProvider 注入；
/// ChatService 内部委派 commitDiagnosisFromContent / parseAndPersist /
/// commitDiagnosisAndSuggestions / handleTrainingResult 四个入口。X-025-ARCH
/// 教训：必须是「独立类 + DI」模式，不可用 extension 拆分。
///
/// 与 DiagnosisCommitter（K-1）/ MessageInjector（K-7）同源同构。
final diagnosisFlowHandlerProvider = Provider<DiagnosisFlowHandler>((ref) {
  final db = ref.watch(appDatabaseProvider);
  // `T-20261210-06`（舰长 2026-12-10 批 3 U2 裁）：merge 收敛溢出的持久化落点。
  // 复用 `error_logs` 的 `diagnosis_overflow` 事件名 —— **不动 schema、不加列**。
  // 只记计数与 id 集合（不写诊断正文），溢出条数 > 0 才触发（由收敛层判）。
  //
  // ★ category 只能是 CHECK 白名单里的值（`tables.dart` ErrorLogs：general/api/
  //   database/render/network/skill/validation，**无 diagnosis**）；生产侧
  //   `diagnosis_failure` 行经 `ErrorHandler.captureError` 同样被归一化成
  //   `general`。所以这里直接写 `general` + `context.event` 名，读侧按
  //   `context.event` 查，与既有诊断失败行口径一致。
  final errorLogRepo = ErrorLogRepository(db);
  final reviewGate = CrossPieceReviewGate(
    llmClient: ref.watch(llmClientProvider),
    appStateRepo: AppStateRepository(db),
    errorLogRepo: errorLogRepo,
  );
  registerCrossPieceReviewGate(reviewGate);
  ref.onDispose(() => registerCrossPieceReviewGate(null));
  setDiagnosisOverflowSink((report) {
    errorLogRepo
        .insertErrorLog(
          level: 'warn',
          category: 'general',
          message:
              'merge 收敛溢出 ${report.overflow.length} 条'
              '（上限 $kMergeDisplayCap / 收到 ${report.rawCount}）',
          context: {
            'event': 'diagnosis_overflow',
            'cap': kMergeDisplayCap,
            'rawCount': report.rawCount,
            'dedupedCount': report.dedupedCount,
            'displayedCount': report.displayedCount,
            'overflowCount': report.overflow.length,
            'overflowIds': report.overflow
                .map((s) => s.syndromeId)
                .toList(growable: false),
          },
        )
        .ignore();
  });
  ref.onDispose(() => setDiagnosisOverflowSink(null));
  return DiagnosisFlowHandler(
    sessionRepo: SessionRepository(db),
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    // 复用 reference capability provider，与生产侧同一实例
    referenceRepo: ref.watch(referenceCapabilityProvider),
    chapterRepo: ChapterRepository(db),
    teacherSuggestionRepo: TeacherSuggestionRepository(db),
    llmClient: ref.watch(llmClientProvider),
    // 协议块落库 + 阶段迁移 / 协议块字符串构造 / 系统消息注入，
    // 全部经 DI 复用 provider，单例保证串行一致性
    diagnosisCommitter: ref.watch(diagnosisCommitterProvider),
    messageInjector: ref.watch(messageInjectorProvider),
    diagnosis: ref.watch(diagnosisCapabilityProvider),
    genUi: ref.watch(genUiCapabilityProvider),
    // X-041c：可选仓储装配，不传则跳过 training_results 落库（不破坏现有测试构造）
    trainingResultRepo: TrainingResultRepository(db),
    // 大纲记忆仓储装配，K-9 单独使用；与其他 K-x provider 模式一致
    outlineRepo: OutlineRepository(db),
    // P0-a 锚定率（AER）明细落库。`evidence` 在设计上不持久化（active_problem
    // 无该列 / diagnosis_summary 只有聚合 / messages 已剥协议块），不落则每次
    // 诊断的样本永久丢失。落点用既有埋点表，不新增表、不改 schema。
    pilotMetricsRepo: ref.watch(pilotMetricsRepositoryProvider),
    // 批 1（裁点 1 乙）：编辑观察仓储注入，供摘要卡读该 session 最近一条观察。
    editorObservationRepo: EditorObservationRepository(db),
    // G10（2026-12-12）：归因键读数要读 app_state 的诊断温度档。
    appStateRepo: AppStateRepository(db),
    // C78 批次3（FR-10）：批次沉淀登记到内存态注册表（ADR-C78 冲突 C，
    // 不落库；重启后提示卡消失——如实标注语义在卡片/角色页横幅）
    onFactBatch: ({required messageId, required count, required manuscriptId}) {
      ref
          .read(factBatchProvider.notifier)
          .register(
            messageId: messageId,
            count: count,
            manuscriptId: manuscriptId,
          );
    },
    // T-20261224-01：回填行落库成功 → 置脏信号，两宿主 listen 后整批水合各自 store。
    onSummaryApplied: (messageId, sessionId) {
      ref.read(observationBackfillSignalProvider.notifier).state =
          observationBackfillRecord(messageId: messageId, sessionId: sessionId);
    },
  );
});

/// ChatService Provider
///
/// 生产环境依赖所有 Repository + LlmClient 构造；
/// 测试可 override 注入 fake（如 FakeChatService）
final chatServiceProvider = Provider<ChatService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return ChatService(
    sessionRepo: SessionRepository(db),
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    // CR-35：此前用 ref.read，而同文件 messageInjector(:149) /
    // diagnosisFlowHandler(:181) 用的是 ref.watch。read 不建立依赖，一旦
    // referenceRepositoryProvider 被重建，本 provider 不会跟着重建，就会与
    // 那两个编排器持有的 referenceRepo 变成两个实例（同源分歧，P1-13）。
    referenceRepo: ref.watch(referenceCapabilityProvider),
    llmClient: ref.watch(llmClientProvider),
    // D1/D2 Phase 2：应用状态仓储装配，启用用户自定义教练人格注入
    appStateRepo: AppStateRepository(db),
    teaching: ref.watch(teachingCapabilityProvider),
    // ADR-C74 K-7：系统消息注入编排器装配；ChatService 改为委派，
    // 5 个 _inject* 入口全部走 _messageInjector.*，X-025-ARCH 教训：
    // 「独立类 + DI」是拆分硬上限（≤ 50 行/函数）的唯一正确路径。
    messageInjector: ref.watch(messageInjectorProvider),
    // ADR-C74 K-9：诊断流编排器装配；ChatService 改为委派，
    // commitDiagnosisFromContent / parseAndPersist / commitDiagnosisAndSuggestions /
    // handleTrainingResult 四个入口全部走 _diagnosisFlowHandler.*，
    // 与 K-1 / K-7 同模式（独立类 + DI），不再用 extension 拆服务层。
    diagnosisFlowHandler: ref.watch(diagnosisFlowHandlerProvider),
  );
});

/// 实时通道观察服务（批次68 B62j A7 双模型分级·实时通道）
///
/// 轻 prompt：只跑 Editor 观察（editor-observation skill + 轻量约束），
/// 低延迟反馈，不接 Reviewer/Teacher/全量诊断。复盘通道保持 ChatService 全量。
final realtimeObservationServiceProvider = Provider<RealtimeObservationService>(
  (ref) {
    final db = ref.watch(appDatabaseProvider);
    return RealtimeObservationService(
      llmClient: ref.watch(llmClientProvider),
      sessionRepo: SessionRepository(db),
      editorObservationRepo: EditorObservationRepository(db),
    );
  },
);

/// Session bootstrap AsyncNotifier
///
/// build() 执行 bootstrap 逻辑：
///   1. 取或建默认会话（优先级：显式目标 > 上次会话 > updated_at 最新 > 新建）
///      选定后持久化 LAST_SESSION_KEY（批次 50 对齐 RN initSession）
///
/// ADR-C122：问卷退役后不再做弹窗判定；纯新手模式由「➕」入口触发。
class SessionBootstrapNotifier extends AsyncNotifier<SessionBootstrapState> {
  /// 显式会话目标（drawer 切换/新建后设置；null 表示走默认解析）
  /// 重启后 Notifier 重建，回到「上次会话」恢复行为（批次 50）
  String? _targetSessionId;

  @override
  Future<SessionBootstrapState> build() async {
    final db = ref.watch(appDatabaseProvider);
    final lastStorage = ref.watch(lastSessionStorageProvider);
    final sessionRepo = SessionRepository(db);

    // 1. 取或建默认会话（复刻 useBootstrap L26-39 + 批次 50 会话恢复）
    final sessionId = await _resolveSessionId(sessionRepo, lastStorage);

    // 对齐 RN initSession（chat-store.ts L79）：选定会话后持久化 LAST_SESSION_KEY
    await _persistLastSessionId(lastStorage, sessionId);

    return (sessionId: sessionId);
  }

  /// 解析本次启动要用的会话，优先级：
  /// 显式目标（drawer 切换/新建）> LAST_SESSION_KEY（SecureStore 恢复）>
  /// updated_at 最新会话（[SessionRepository.listSessions] 已按 updated_at DESC）
  /// > 新建空白会话
  ///
  /// 存在性校验：SecureStore 恢复 / 显式目标的会话可能已被删除或清库，直接采用
  /// 会在 INSERT messages 时外键约束失败（无法发送消息），故失效一律回退。
  Future<String> _resolveSessionId(
    SessionRepository sessionRepo,
    LastSessionStorage lastStorage,
  ) async {
    final sessions = await sessionRepo.listSessions();
    final validIds = {for (final s in sessions) s.id};
    if (_targetSessionId != null && validIds.contains(_targetSessionId)) {
      return _targetSessionId!;
    }
    // CR-33：读取失败不应阻断启动——「恢复到上次会话」只是体验优化，
    // 取不到时往下走「updated_at 最新 / 新建」即可，应用照样可用。
    final lastId = await _readLastSessionId(lastStorage);
    if (lastId != null && lastId.isNotEmpty && validIds.contains(lastId)) {
      return lastId;
    }
    if (sessions.isNotEmpty) return sessions.first.id;
    return sessionRepo.createBlankSession();
  }

  /// 读取上次会话 ID；SecureStore 抛异常（keystore 不可用 / 平台通道未就绪）
  /// 时降级为 null 并留痕，不阻断 bootstrap。
  Future<String?> _readLastSessionId(LastSessionStorage storage) async {
    try {
      return await storage.getLastSessionId();
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: '读取 LAST_SESSION 失败，回退默认会话解析',
        context: {'error': '$e'},
        stack: st.toString(),
      );
      return null;
    }
  }

  /// 持久化上次会话 ID。
  ///
  /// CR-33：写入失败**只影响下次启动恢复到哪个会话**，不影响本次使用；
  /// 但此前它未做降级，SecureStore 一抛异常整个 build 就失败，
  /// ChatPage 落到「初始化失败，请重试」且无重试入口 → 应用主页面不可用。
  Future<void> _persistLastSessionId(
    LastSessionStorage storage,
    String sessionId,
  ) async {
    try {
      await storage.setLastSessionId(sessionId);
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: '持久化 LAST_SESSION 失败，本次会话不受影响',
        context: {'sessionId': sessionId, 'error': '$e'},
        stack: st.toString(),
      );
    }
  }

  /// 切换会话（对齐 RN switchSession）：设置目标后重新 bootstrap
  Future<void> switchTo(String sessionId) async {
    _targetSessionId = sessionId;
    await refresh();
  }

  /// 新建会话并切换（对齐 RN createAndSwitchSession）
  Future<void> createNew() async {
    final db = ref.read(appDatabaseProvider);
    final sessionRepo = SessionRepository(db);
    final id = await sessionRepo.createOrReuseBlankSession();
    _targetSessionId = id;
    await refresh();
  }

  /// 刷新 bootstrap 状态
  ///
  /// onboarding 完成后调用：questionnaire_completed 已写入，
  /// 重新执行 build 后 shouldShowOnboarding 应为 false
  Future<void> refresh() async {
    ref.invalidateSelf();
    // 等待新的 build 完成（future 在 invalidateSelf 后会指向新的 computation）
    await future;
  }
}

final sessionBootstrapProvider =
    AsyncNotifierProvider<SessionBootstrapNotifier, SessionBootstrapState>(
      SessionBootstrapNotifier.new,
    );
