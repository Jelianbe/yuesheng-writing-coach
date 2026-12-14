// ─────────────────────────────────────────────────────────────
// DiagnosisFlowHandler — 诊断流编排器（独立类）
//
// ADR-C74 批次 K-9 拆分重构产物。从 ChatService 抽出 sendMessage
// 主流程中 4 个诊断链路方法（聚类 B 诊断链）：
//   - commitDiagnosisFromContent（公开委派，K-9 后续可瘦身）
//   - _parseAndPersist
//   - _commitDiagnosisAndSuggestions
//   - _handleTrainingResult
//
// ★ 现状披露（2026-10-12 D5-B1 订正，外部评审 N3）：上述「4 个方法」是
//   **K-9 迁入时的起点**，不是当前职责面。本类现已承载落库序列、阶段迁移、Teacher 触发、GenUI 卡片、事实抽取、V3 埋点、风格画像旁路等多类关注点；
//   ADR-0005 D3 又新增 5 阀裁决链的调用透传。行数与成员数以 `wc -l` / grep
//   实测为准，**不以本头注为准**（头注只写迁入史；U7 排期见
//   `.ai/reports/2026-10-12-诊断链二次排期-0005与0006合并序列.md` D5 节）。
//
// 字段依赖建模原则（同 DiagnosisCommitter / MessageInjector 样板）：
//   - 必备依赖（required）：10 个仓储 / 服务 / 编排器
//   - 可选依赖（X-041c 模式）：1 个 nullable 仓储，不装配则跳过对应落库
//   - 能力（capability 注入）：1 个 DiagnosisCapability
//   - 内部状态：0（连续失败计数已迁至 DiagnosisFailureTracker，A2 真分解）
//
// 实施节奏（K-9 / A2）：
//   K-9：迁 4 个诊断链方法 + _readOutlineEntityCount helper
//   A2 ：失败计数 + 原因留痕 + 失败卡 → diagnosis_failure_tracker.dart
//        日志片段拼装 → diagnosis_drop_log.dart
//
// 关键不变量：
//   - chatServiceProvider 注入本类实例；ChatService 改为委派
//   - 与 MessageInjector（K-7）/ DiagnosisCommitter（K-1 ~ K-5）同源同构
//   - X-025-ARCH 教训：必须是「独立类 + DI」模式，不可用 extension 拆分
// ─────────────────────────────────────────────────────────────

// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:writingcoach/config/svc_copy.dart';
import 'package:writingcoach/contracts/diagnosis_capability.dart'
    show DiagnosisCapability;
import 'package:writingcoach/contracts/genui_capability.dart'
    show GenUiCapability, GenUiComponent;
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart'
    show ActiveProblemView, DiagnosisInput, DiagnosisRepository;
import 'package:writingcoach/data/repositories/editor_observation_repository.dart'
    show EditorObservationRepository;
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/pilot_metrics_repository.dart'
    show PilotEventTypes, PilotMetricsRepository;
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/services/chat_gates.dart'
    show persistTeacherSuggestion, shouldTriggerTeacherForDiagnosis;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import 'package:writingcoach/services/chat_training_parser.dart'
    show parseTrainingProtocol, stripTrainingBlock;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_attribution_key.dart';
import 'package:writingcoach/services/diagnosis_drop_log.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_service.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/diagnosis_outline_material.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/diagnosis_run_store.dart';
import 'package:writingcoach/services/diagnosis_save_gap.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show kDiagnosisEnd, kDiagnosisStart, ParseResult, stripDiagnosisBlock;
import 'package:writingcoach/services/diagnosis_service.dart';
// S3（T-20261108-02 · R-027 已批）：出口三折叠条 payload 随诊断卡落库
import 'package:writingcoach/services/discovery_card_payload.dart';
// V3 埋点（ADR-0005）：出块事件 = 假报判读口径的分母，必须在解析成功处登记
import 'package:writingcoach/services/diagnosis_signal_monitor.dart';
import 'package:writingcoach/services/fact_parser.dart' show stripFactBlock;
import 'package:writingcoach/services/genui_parser.dart' show stripGenuiBlock;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show
        GenuiCardPayload,
        buildSuggestionPayload,
        insertGenuiCard,
        insertTeacherSuggestionCard;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show insertDiagnosisSummaryCard;
import 'package:writingcoach/services/summary_observation_reader.dart'
    show SummaryObservationReader, SummaryObservationSnapshot;
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/outline_parser.dart'
    show stripOutlineBlock;
import 'package:writingcoach/services/outline_service.dart';
import 'package:writingcoach/services/p0_verify/anchor_probe.dart';
import 'package:writingcoach/services/reply_receipt_guard.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart'
    show kShortChainExcludedSyndromeIds, kNonDiagnosableSyndromeIds;
import 'package:writingcoach/services/interaction_event_service.dart'
    show InteractionEventService;
import 'package:writingcoach/services/teacher_service.dart'
    show TeacherDiagnosisInput, callTeacherStream;
import 'package:writingcoach/services/teacher_validator.dart'
    show TeacherResult;
import 'package:writingcoach/services/training_evaluator.dart'
    show buildEvaluationSummary;
import 'package:writingcoach/services/training_input_builder.dart'
    show ActiveProblemMeta, buildTrainingInputForActiveSyndrome;
import 'package:writingcoach/types/teaching_types.dart';

/// K-9 parseAndPersist 聚合返回（record 具名化，字段访问方式不变）。
typedef ParseAndPersistResult = ({
  bool aborted,
  String displayContent,
  ParsedDiagnosis? diagnosis,
  TeacherResult? teacherResult,
  String messageId,
  String finalContent,
  List<GenUiComponent>? genuiComponents,

  /// ADR-C105 A1：`[YS_TRAINING]` 协议块的模型自主判定。
  /// **从原始回复（fullContent）解析**，与 `displayContent`（已剥协议块）无关。
  TrainingResult? trainingResult,
});

/// K-9 中间结果：解析 + 校验 + 协议剥离后的诊断输出。
/// C78 批次3：factCount / factManuscriptId = 本轮净新增人物断言（FR-10）。
typedef _ParsedOutput = ({
  String displayContent,
  ParsedDiagnosis? diagnosis,
  List<GenUiComponent>? genuiComponents,
  int factCount,
  String? factManuscriptId,

  /// ADR-C105 A1：协议块的模型判定（在剥协议块前、从 fullContent 解析）。
  TrainingResult? trainingResult,
});

/// S4b（R6，Q1 甲）：空正文判真（treatAsValid）时的升级占位文案，
/// 替换病根文案「诊断完成。」——后者把「正常零点评」与「输出故障」
/// 压成一个笼统说法（半静默比全静默更伤信任）。
///
/// 按保存物分型（diagnosis 优先于大纲实体）：
/// - 有诊断块：`诊断数据已保存（N 条症候），但这次教练没有附上文字点评——
///   通常是网络或模型临时故障。`
/// - 仅有大纲实体：`大纲实体已保存（N 条），但这次教练没有附上文字点评——
///   通常是网络或模型临时故障。`
///
/// 硬约束（PRD §6.2）：①「数据已保存」+「缺文字点评」两件事齐说；
/// ② 无「失败/错误」全盘否定措辞（数据其实落库成功）；③ 教学语气
///（对齐 F05 免责句式的温和姿态）。
String _emptyContentPlaceholder({int? syndromeCount, int? entityCount}) =>
    kEmptyContentSavedNotice(
      syndromeCount: syndromeCount,
      entityCount: entityCount,
    );

/// K-9 中间结果：Teacher 触发输出。
typedef _TeacherOutcome = ({String displayContent, TeacherResult? teacher});

/// 诊断流编排器
///
/// K-9 迁入时持有 sendMessage 主流程中 4 个诊断链路方法（步骤 9-11：解析 +
/// 持久化 + 卡片 + 训练结果）；**当前职责面已远超该 4 个方法**（见文件头
/// 「现状披露」）。注入侧判据在 `DiagnosisInjectionService.runDiagnosisFlow`，
/// 本类经 callbacks / output record 参数与 chat_service 主链解耦。
class DiagnosisFlowHandler {
  // ─── 必备依赖（聚类 B 共性）───
  final SessionRepository _sessionRepo;
  final TeachingStateRepository _stateRepo;
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;
  final ReferenceCapability _referenceRepo;
  final ChapterRepository _chapterRepo;
  final TeacherSuggestionRepository _teacherSuggestionRepo;
  final LlmClient _llmClient;
  final DiagnosisService _diagnosisService;
  final DiagnosisCommitter _diagnosisCommitter;
  final MessageInjector _messageInjector;

  // ─── 可选依赖（X-041c 模式：nullable，不装配则跳过对应落库）───
  final TrainingResultRepository? _trainingResultRepo;
  final MasteryGate _masteryGate;

  // ─── 能力（capability 注入）───
  final DiagnosisCapability _diagnosis;
  final GenUiCapability _genUi;

  /// 硬兜底：诊断结果解析后，把这些 ID 的症候从卡片里剥掉。
  /// chat_service 在每次诊断前同步设置（与 prompt 层软过滤互补）。
  Set<String> disabledSyndromeIds = const {};

  // ─── 可选仓储：装配后启用大纲服务懒加载 ───
  final OutlineRepository? _outlineRepo;

  /// 批 1（裁点 1 乙）：编辑观察仓储。可选装配——未注入时摘要卡剧情层为空，
  /// 不抛、不阻断主流程（X-041c 同款 nullable 模式）。
  final EditorObservationRepository? _editorObservationRepo;

  /// X-041c 可选依赖：未装配则跳过 `AER` 明细落库（不破坏现有测试构造）。
  ///
  /// 为什么必须落库而不是只留环形缓冲：`evidence` 在设计上**不持久化**
  /// （`active_problem` 无该列、`diagnosis_summary` 只有聚合、`messages.content`
  /// 已被 `_stripDisplayBlocks` 剥掉协议块）。所以每次诊断错过的样本是**永久**
  /// 丢失的 —— 不是「指标不好看」，是原料拿不回来。
  final PilotMetricsRepository? _pilotMetricsRepo;

  /// 大纲服务懒加载缓存（K-9 从 ChatService._ensureOutlineService 迁出）
  OutlineService? _outlineService;

  /// C78 批次3（FR-10）：批次沉淀回调——messageId 已知后登记
  /// （count, manuscriptId）到内存态注册表（ADR-C78 冲突 C：不落库）。
  /// 可选装配；回调形状与 fact_batch_providers.OnFactBatch 结构一致
  /// （服务层不 import providers，依赖方向保持 services ← 上层装配）。
  final void Function({
    required String messageId,
    required int count,
    required String? manuscriptId,
  })?
  _onFactBatch;

  /// B1 + A2：诊断连续失败计数 / 原因留痕 / 失败卡插入，整体委托本协作者。
  /// 状态从 handler 私有 Map 迁出（基线 `plannedMigrations` 登记的 U7 真分解方向）。
  late final DiagnosisFailureTracker _failureTracker = DiagnosisFailureTracker(
    sessionRepo: _sessionRepo,
  );

  /// G8：摘要卡读侧大纲材料读取协作者（2026-12-12 从本类纯位移抽出）。
  late final DiagnosisOutlineMaterialReader _outlineMaterialReader =
      DiagnosisOutlineMaterialReader(
        referenceRepo: _referenceRepo,
        chapterRepo: _chapterRepo,
        outlineRepo: _outlineRepo,
        onSafeRun: _logSafeRun,
      );

  /// 摘要卡 DTO 装配协作者（2026-12-12 从本类纯位移抽出）。
  final DiagnosisSummaryPayloadBuilder _summaryPayloadBuilder =
      const DiagnosisSummaryPayloadBuilder();

  /// G10：归因键读数（模型 id / 温度档）；appState 未装配 ⇒ 温度档为 null。
  final AppStateRepository? _appStateRepo;
  late final DiagnosisAttributionKeyReader _attributionKeyReader =
      DiagnosisAttributionKeyReader(
        llmClient: _llmClient,
        appStateRepo: _appStateRepo,
      );

  DiagnosisFlowHandler({
    required SessionRepository sessionRepo,
    required TeachingStateRepository stateRepo,
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    required TeacherSuggestionRepository teacherSuggestionRepo,
    required LlmClient llmClient,
    required DiagnosisCommitter diagnosisCommitter,
    required MessageInjector messageInjector,
    required DiagnosisCapability diagnosis,
    required GenUiCapability genUi,
    TrainingResultRepository? trainingResultRepo,
    OutlineRepository? outlineRepo,
    PilotMetricsRepository? pilotMetricsRepo,
    EditorObservationRepository? editorObservationRepo,
    AppStateRepository? appStateRepo,
    void Function({
      required String messageId,
      required int count,
      required String? manuscriptId,
    })?
    onFactBatch,
  }) : _sessionRepo = sessionRepo,
       _stateRepo = stateRepo,
       _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo,
       _referenceRepo = referenceRepo,
       _chapterRepo = chapterRepo,
       _teacherSuggestionRepo = teacherSuggestionRepo,
       _llmClient = llmClient,
       _diagnosisService = DiagnosisService(
         diagnosisRepo: diagnosisRepo,
         studentModelRepo: studentModelRepo,
       ),
       _diagnosisCommitter = diagnosisCommitter,
       _messageInjector = messageInjector,
       _diagnosis = diagnosis,
       _genUi = genUi,
       _trainingResultRepo = trainingResultRepo,
       _masteryGate = MasteryGate(trainingResultRepo),
       _outlineRepo = outlineRepo,
       _editorObservationRepo = editorObservationRepo,
       _pilotMetricsRepo = pilotMetricsRepo,
       _appStateRepo = appStateRepo,
       _onFactBatch = onFactBatch;

  /// SafeRun 降级统一留痕（CR-51）：失败路径不阻断主流程，debugPrint +
  /// captureError 落 error_logs。[unsavedFor] 非空 = 「诊断结果本轮未落库」
  /// 族，同步登记内存态缺口表；其余 18 处无关降级不传此参，不会误报。
  void _logSafeRun(String stage, Object e, StackTrace s, [String? unsavedFor]) {
    debugPrint('[SafeRun] $stage: $e');
    ErrorHandler.instance.captureError(
      level: 'error',
      category: 'database',
      message: '[SafeRun] $stage: $e',
      stack: s.toString(),
    );
    if (unsavedFor != null) diagnosisSaveGapStore.register(unsavedFor);
  }

  /// FR-10：count > 0 才登记（无新增不发提示卡——「沉淀 N 条」必须真实）。
  void _notifyFactBatch({
    required String messageId,
    required int count,
    required String? manuscriptId,
  }) {
    if (count <= 0) return;
    _onFactBatch?.call(
      messageId: messageId,
      count: count,
      manuscriptId: manuscriptId,
    );
  }

  // ════════════════════════════════════════════════════════════
  // Helpers
  // ════════════════════════════════════════════════════════════

  /// 懒加载大纲服务（批次7 O2，从 ChatService._ensureOutlineService 迁出）
  OutlineService? _ensureOutlineService() {
    _outlineService ??= _outlineRepo != null
        ? OutlineService(_outlineRepo)
        : null;
    return _outlineService;
  }

  /// A2：把「出块埋点 + 成败记录 + 原因留痕」收口为一处。
  ///
  /// 两条链路（`commitDiagnosisFromContent` 长文入口 / `_parseAndValidate` 短链路）
  /// 原本各写同样形状的调用 ⇒ 内联两份必然漂移。本方法只摊平参数，
  /// **不改任何判定口径**：`success` 仍是 `diagnosis != null`，埋点仍先于记录。
  /// 计数 / 留痕 / 插卡三件事本身在 `diagnosis_failure_tracker.dart`。
  Future<void> _recordOutcomeFromParse(
    String sessionId, {
    required ParseResult rawParse,
    required ParsedDiagnosis? diagnosis,
    required bool attempted,

    /// `T-20261210-03` AC1：这一轮的 raw 响应全文。**只用于失败分支算指纹**
    /// （长度 + 前缀 hash 落 `error_logs.context`），不落库、不进 prompt。
    String? failureContent,
  }) async {
    _recordBlockEmittedSignal(diagnosis, inDiagnosisBlock: attempted);
    await _failureTracker.record(
      sessionId: sessionId,
      attempted: attempted,
      success: diagnosis != null,
      rejectReason: rawParse.rejectReason,
      syndromeCount: diagnosis?.syndromes.length,
      onInsertFailed: _logSafeRun,
      failureContent: failureContent,
    );
  }

  /// 批次74：快速读取某章节对应手稿下的实体数（从 extension ChatServiceDiagnosis
  /// 迁出）。仅用于 _parseAndPersist combinedContent 空时判真故障。
  Future<int> _readOutlineEntityCount(String chapterId) async {
    try {
      final outlineService = _ensureOutlineService();
      if (outlineService == null) return 0;
      final chapter = await _chapterRepo.getChapter(chapterId);
      if (chapter == null) return 0;
      final ctx = await outlineService.buildEntityIndexContext(
        chapter.manuscriptId,
      );
      if (ctx == null) return 0;
      return '\n$ctx'.split('\n- [').length - 1;
    } catch (e, s) {
      _logSafeRun('大纲实体检索计数失败', e, s);
      return 0;
    }
  }

  // ════════════════════════════════════════════════════════════
  // 4 个诊断链方法 — 4 步委派 + 1 公开 API
  // ════════════════════════════════════════════════════════════

  /// 公开 API：分块诊断完整输出落库（D4-A）。由 WritingCoachPanel /
  /// ChatDiagnosisController 调用；[chapterContent] 非空时补齐长文链路原先
  /// 缺失的教师建议 + GenUI 卡片（AI-002：长/短链路下游副作用须一致）。
  Future<String> commitDiagnosisFromContent({
    required String sessionId,
    required String fullContent,
    String? chapterContent,
    // S3：本轮发现层折叠条数据（null = 未走到发现层 ⇒ 卡片不落 key ⇒ S0）。
    DiscoverySectionCard? discovery,
  }) async {
    // 合并 / 跨章唯一出口：排 P031+P022（乙-2：P022 入 kNonDiagnosableSyndromeIds，三侧统一不报）。
    final rawParse = _filterDisabled(
      _diagnosis.parseDiagnosis(fullContent),
      extraExcluded: kNonDiagnosableSyndromeIds,
    );
    final parsed = await _parseDiagnosisFromContent(
      fullContent: fullContent,
      rawParse: rawParse,
    );
    final persisted = await _persistOutlineAndStrip(
      sessionId: sessionId,
      fullContent: fullContent,
      displayContent: parsed.displayContent,
    );
    final messageId = await _writeAssistantMessage(
      sessionId,
      persisted.cleaned,
    );
    _notifyFactBatch(
      messageId: messageId,
      count: persisted.factCount,
      manuscriptId: persisted.factManuscriptId,
    );
    final diagnosis = parsed.diagnosis;
    await _emitDiagnosisDownstream(
      sessionId: sessionId,
      messageId: messageId,
      fullContent: fullContent,
      diagnosis: diagnosis,
      chapterContent: chapterContent,
      discovery: discovery,
    );
    // V3 埋点（ADR-0005）：长文链路同样出块 ⇒ 分母必须含此路径（否则质疑率虚高）；
    // A2：出块埋点与成败记录同处收口，原因随之落日志。本路径 attempted 恒 true。
    await _recordOutcomeFromParse(
      sessionId,
      rawParse: rawParse,
      diagnosis: diagnosis,
      attempted: true,
      failureContent: fullContent,
    );
    return messageId;
  }

  /// 诊断对象落定后的**下游副作用**：GenUI 卡片 → 锚点探针 → commit。
  ///
  /// 卡片无条件插（与短链路同序）；探针**必须在 commit 之前**。
  Future<void> _emitDiagnosisDownstream({
    required String sessionId,
    required String messageId,
    required String fullContent,
    required ParsedDiagnosis? diagnosis,
    required String? chapterContent,
    required DiscoverySectionCard? discovery,
  }) async {
    // C103：长文链路补齐 GenUI 卡片（短链路在 commit 前插入，卡片顺序一致）。
    await _insertGenuiCardFromContent(sessionId, fullContent);
    if (diagnosis == null) return;
    // 顺序保持在 commit 之前：commit 若抛错，探针记录已经落下。
    // 锚定结果只依赖诊断对象与原文，与落库成败无关 —— 观测数据不该
    // 因为 commit 失败而一起丢（那正好是最需要看的那一次）。
    await _probeAnchors(sessionId, diagnosis, chapterContent);
    await _commitDiagnosisWithTeacher(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      chapterContent: chapterContent,
      discovery: discovery,
    );
  }

  /// P0-a 锚定探针（旁路观测，**零行为变更**）。用**整章原文**锚定（合并后
  /// 条目不带块索引，逐块锚定得先在 merge 阶段保留来源块、会动 merge 契约）。
  /// 失败静默（同 [applyPhaseMigration] 旁路纪律），也**不**上 `error_logs` ——
  /// 探针自身故障混进产品错误率会搅浑指标，之后说不清错误率升的是哪一类。
  /// **未测也落库**：`skip` 行是「这条链路没拿到原文」的唯一证据（未测 ≠ 0 命中）。
  Future<void> _probeAnchors(
    String sessionId,
    ParsedDiagnosis diagnosis,
    String? chapterContent,
  ) async {
    try {
      final evidence = <String, List<String>>{};
      for (final s in diagnosis.syndromes) {
        // 同一症候 ID 出现两次时不覆盖（覆盖会让分母少算），改为合并。
        (evidence[s.syndromeId] ??= <String>[]).addAll(s.evidence);
      }
      final report = probeAnchors(
        sourceText: chapterContent,
        evidenceBySyndrome: evidence,
      );
      AnchorProbeLog.instance.record(sessionId, report);
      // await 而非 fire-and-forget：异步异常逃不出这里（上面的 catch 抓不到），
      // 探针故障会冒到 Zone 层。一条本地 insert 的延迟可忽略。
      await _pilotMetricsRepo?.recordEvent(
        sessionId: sessionId,
        eventType: PilotEventTypes.anchorProbe,
        payload: report.toPayload(),
      );
    } catch (e) {
      debugPrint('[AnchorProbe] probe failed: $e');
    }
  }

  /// C103：长文（批处理）链路「诊断落库序列 + 教师建议」组合。抽出以把
  /// [commitDiagnosisFromContent] 控制在 50 行内，并保持 GenUI → commit → 教师顺序。
  Future<void> _commitDiagnosisWithTeacher({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? chapterContent,
    required DiscoverySectionCard? discovery,
  }) async {
    final ref = await _resolvePrimaryRef(sessionId);
    await _runDiagnosisCommitSequence(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      refType: ref.refType,
      refId: ref.refId,
      discovery: discovery,
      materialText: chapterContent,
    );
    if (chapterContent != null) {
      await _triggerTeacherForLongPath(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        chapterContent: chapterContent,
      );
    }
  }

  /// C103：长文（批处理）链路 GenUI 卡片补齐（短链路在 commit 前插入同一卡片）。
  ///
  /// 原长文链路 [commitDiagnosisFromContent] 完全未解析/插入 GenUI 组件，导致
  /// 长文诊断不展示 GenUI 卡。复用短链路同一 [_insertGenuiCardIfAny]。
  Future<void> _insertGenuiCardFromContent(
    String sessionId,
    String fullContent,
  ) async {
    await _insertGenuiCardIfAny(sessionId, _genUi.parseGenuiBlock(fullContent));
  }

  /// C103：长文（批处理）链路教师建议补齐（短链路经 [_triggerTeacherForDiagnosis]）。
  ///
  /// 长文为批处理提交、主回复流式已结束，故直调 [callTeacherStream] 并传
  /// no-op onStream（不触发流式 UI）。仅在 [shouldTriggerTeacherForDiagnosis]
  /// 命中时触发，结果经 [_persistTeacherSuggestionIfAny] 落库为建议卡。
  ///
  /// C113（G1-b）：此处**有意不做 directExplain 短路**（即不判
  /// `directExplainThreshold` / `inDirectExplain`）。长链入口
  /// [commitDiagnosisFromContent]（progressive / 超长分块诊断）不经
  /// `ChatService._applyDiagnosisInjection`，**从不向学员注入「编号清单先选哪条」
  /// 的全貌呈现 prompt**——学员没有「先选一条」的交互，教师建议卡是该批处理路径的
  /// 正常产物。短链 [_triggerTeacherForDiagnosis] 的 `!inDirectExplain` 门控
  /// （diagnosis_flow_handler.dart:866）因此**不需要**对称透传到这里；若未来长链
  /// 也改为「先给编号清单、等学员选」，则须同步补短路。
  Future<void> _triggerTeacherForLongPath({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String chapterContent,
  }) async {
    if (!shouldTriggerTeacherForDiagnosis(diagnosis.syndromes)) return;
    final teacherStream = await callTeacherStream(
      _llmClient,
      TeacherDiagnosisInput(
        diagnosis: diagnosis,
        chapterContent: chapterContent,
      ),
      (_) {},
    );
    if (teacherStream.teacher != null) {
      await _persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: teacherStream.teacher!,
        messageId: messageId,
        diagnosis: diagnosis,
        rapidFire: false,
        flowBypassed: false,
      );
    }
  }

  /// 私有 helper：解析 + 第二层 JSON 校验（提取自 commitDiagnosisFromContent）。
  Future<({String displayContent, ParsedDiagnosis? diagnosis})>
  _parseDiagnosisFromContent({
    required String fullContent,
    required ParseResult rawParse,
  }) async {
    // ADR-C63：仅在有异常时输出，正常路径不增加噪声
    final dropLog = diagnosisDropLog(rawParse);
    if (dropLog.isNotEmpty) {
      debugPrint('[ChatService] commitDiagnosisFromContent 解析诊断$dropLog');
    }
    String displayContent = rawParse.displayContent;
    ParsedDiagnosis? diagnosis = rawParse.diagnosis;

    if (diagnosis != null) {
      final startIndex = fullContent.indexOf(kDiagnosisStart);
      final endIndex = fullContent.indexOf(
        kDiagnosisEnd,
        startIndex + kDiagnosisStart.length,
      );
      if (startIndex != -1 && endIndex != -1) {
        final jsonStr = fullContent
            .substring(startIndex + kDiagnosisStart.length, endIndex)
            .trim();
        try {
          // jsonDecode 返回 dynamic。本调用位于 try 内：cast 失败与原先「传入
          // 非 Map 再由下游取键抛错」走的是同一个 catch ⇒ 零行为变更
          // （严格模式 argument_type_not_assignable）。
          final rawJson = jsonDecode(jsonStr) as Map<String, dynamic>;
          final validation = _diagnosis.validateDiagnosisOutput(
            rawParse.displayContent,
            rawJson,
          );
          displayContent = validation.displayContent;
          diagnosis = validation.diagnosis;
        } catch (e, s) {
          _logSafeRun('JSON 解析失败沿用 rawParse', e, s);
        }
      }
    }
    return (displayContent: displayContent, diagnosis: diagnosis);
  }

  /// 私有 helper：大纲/事实沉淀 + 协议块剥离（提取自 commitDiagnosisFromContent）。
  /// C78 批次3：返回剥离后内容 + 本轮净新增人物断言（FR-10，messageId 生成后登记）。
  Future<({String cleaned, int factCount, String? factManuscriptId})>
  _persistOutlineAndStrip({
    required String sessionId,
    required String fullContent,
    required String displayContent,
  }) async {
    // 批次74 A1：D4-A 渐进诊断也沉淀大纲 + 写确认卡
    await _diagnosisCommitter.applyOutlineEntitiesFromContent(
      sessionId: sessionId,
      fullContent: fullContent,
    );
    // A6：D4-A 路径也沉淀事实到 TKG 三表
    final outcome = await _diagnosisCommitter.applyFactExtractionFromContent(
      sessionId: sessionId,
      fullContent: fullContent,
    );
    // 批次74：剥离 [YS_ENTITY] 协议块（防原始 JSON 落库）
    var cleaned = stripOutlineBlock(displayContent);
    // A6：剥离 [YS_FACT] 协议块
    cleaned = stripFactBlock(cleaned);
    // ADR-C105 A1/N6：本链路（长文/分块）此前**只剥 OUTLINE+FACT** ——
    // 既漏 TRAINING，也漏 GENUI（而 commitDiagnosisFromContent 会 parseGenuiBlock
    // 插卡 ⇒ 卡插了、原文块没剥，用户可见原始 JSON）。两处一并补齐。
    cleaned = stripGenuiBlock(cleaned);
    cleaned = stripTrainingBlock(cleaned);
    // T-20261208-03：诊断协议块兜底剥离（教师段串味 / 残留第二块等场景）。
    cleaned = stripDiagnosisBlock(cleaned);
    return (
      cleaned: cleaned,
      factCount: outcome.count,
      factManuscriptId: outcome.manuscriptId,
    );
  }

  /// 私有 helper：写入 assistant 消息（提取自 commitDiagnosisFromContent）。
  Future<String> _writeAssistantMessage(
    String sessionId,
    String displayContent,
  ) async {
    var content = displayContent;
    if (content.trim().isEmpty) {
      content = kDiagnosisEmptyFallback;
      // FIX-1（2026-09-23）：空输出静默兜底补留痕——此前仅 debugPrint，release
      // 构建完全静默（真机复现证据：logcat 被拒原因=suggested_actions_invalid +
      // error_logs 无记录 + diagnosis_results 无落库，用户只见「诊断完成」）。
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'diagnosis',
        message: '[FIX-1] 诊断输出为空，已兜底告知未拿到结论 | sessionId=$sessionId',
      );
    }
    final messageId = await _sessionRepo.addMessage(
      sessionId,
      'assistant',
      content,
    );
    debugPrint(
      '[ChatService] commitDiagnosisFromContent: assistant 消息已写入 | messageId=$messageId | contentLen=${content.length}',
    );
    return messageId;
  }

  /// ADR-0011：断流标记落库（转接 `SessionRepository.markMessageTruncated`）。
  /// 由 `DiagnosisInjectionService` 在判定「未见 [DONE]」时就地调用，先库后 UI。
  Future<void> markMessageTruncated(String messageId) =>
      _sessionRepo.markMessageTruncated(messageId);

  /// 私有 helper：解析主引用（提取自 commitDiagnosisFromContent）。
  Future<({String? refType, String? refId})> _resolvePrimaryRef(
    String sessionId,
  ) async {
    try {
      final refs = await _referenceRepo.listReferences(sessionId);
      if (refs.isNotEmpty) {
        final primary = refs.firstWhere(
          (r) => r.isPrimary == 1,
          orElse: () => refs.first,
        );
        return (refType: primary.refType, refId: primary.refId);
      }
    } catch (e, s) {
      _logSafeRun('引用查询失败', e, s);
    }
    return (refType: null, refId: null);
  }

  /// 两条诊断路径共用的落库序列（CR-50：消除双实现分歧）。
  ///
  /// ADR-C74 K-9 拆分后，widget 端 [commitDiagnosisFromContent]（超长分块
  /// 诊断 >4000 字）与 ChatService 内部 [commitDiagnosisAndSuggestions]
  /// （单次诊断 ≤4000 字）各自实现了一份「提交历史 → 重置子阶段 → 卡片 →
  /// 阶段迁移 → 风格画像」，但**顺序不一致**：旧 A 是「卡片→阶段迁移」、
  /// 旧 B 是「阶段迁移→卡片」。两者都经 sessionRepo.addMessage 写 messages
  /// 表，而阶段迁移内部还会插升级卡 → 消息流中的卡片排列在两条路径下相反
  /// （用户可见：同一份诊断，长短文本下卡片顺序不一致）。
  ///
  /// 收敛为唯一实现，顺序定为「诊断卡 → 阶段迁移 → 风格画像」：
  /// 先展示诊断结果再展示阶段升级更符合阅读顺序；风格画像是旁路（写
  /// student_model 表、不进消息流），放最后最安全。
  ///
  /// ★ D4/O1 顺序不变量（2026-10-12 判决性实验实证，锁测试见
  /// `test/services/d4_o1_double_owner_test.dart`）：
  /// step1 的解锁族（[DiagnosisService.checkAndResolveMastered] /
  /// [DiagnosisService.autoCheckAndUnlock] → resolveSyndromesBatch）**必须
  /// 先于** step4 的 applyPhaseMigration —— M4-A 自动迁移的触发条件读的是
  /// **解锁后**的 active_problems（`diagnosis_committer.dart` 的
  /// `_applyAutomaticMigration`）。逆序会让「最后一题达标的那一轮」看不到
  /// 已解锁状态 ⇒ 同轮不升阶、延迟到下一轮（实验 B1 已变红证实）。
  /// ⇒ 这两步不是可互换的编排，是**载荷顺序**；调整前须重跑该实验。
  Future<void> _runDiagnosisCommitSequence({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? refType,
    required String? refId,
    bool isTeachingRound = false,
    DiscoverySectionCard? discovery,
    String? materialText,
    String? advice,
  }) async {
    try {
      await _diagnosisService.commitDiagnosisWithHistory(
        await _buildDiagnosisInput(
          sessionId: sessionId,
          messageId: messageId,
          diagnosis: diagnosis,
          refType: refType,
          refId: refId,
          isTeachingRound: isTeachingRound,
          chapterText: materialText,
        ),
      );
      await _reportFingerprintGroup(sessionId); // v52 归组读数（见方法注释）
      // T-20261207-11：诊断成功收尾后跑一次入口自动轻观察（不写消息、失败不阻断）。
      // 必须在摘要卡取数之前落库，本轮摘要卡 / 详情面板才能读到本条观察。
      await _runEntryObservation(
        sessionId: sessionId,
        messageId: messageId,
        materialText: materialText,
        refType: refType,
        refId: refId,
      );
      try {
        await _stateRepo.updateSubphase(sessionId, null);
      } catch (e, s) {
        _logSafeRun('诊断后重置子阶段', e, s);
      }
      await _afterDiagnosisCommitted(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        advice: advice,
        discovery: discovery,
        materialText: materialText,
      );
    } catch (e, s) {
      _logSafeRun('诊断写入', e, s, messageId);
    }
  }

  /// 落库成功后的收尾段（摘要卡 → 阶段迁移 → 风格画像 → 埋点）。
  ///
  /// **顺序是载荷顺序，不是编排偏好**：摘要卡必须在阶段迁移之前（卡面读的是
  /// 迁移前的解锁态）；`applyPhaseMigration` 必须读**解锁后**的 active_problems
  /// （见 `_runDiagnosisCommitSequence` 头部 M4-A 说明）。调整前须重跑实验 B1。
  Future<void> _afterDiagnosisCommitted({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    String? advice,
    DiscoverySectionCard? discovery,
    String? materialText,
  }) async {
    await _insertDiagnosisSummaryCard(
      sessionId: sessionId,
      diagnosis: diagnosis,
      messageId: messageId,
      advice: advice,
      discovery: discovery,
      chapterText: materialText,
    );
    await _diagnosisCommitter.applyPhaseMigration(
      sessionId: sessionId,
      diagnosis: diagnosis,
    );
    await _persistStyleProfileIfAny(sessionId, diagnosis.styleProfile);
    // 批十六（§4-513 续）：落库序列全成功后恰 1 次；只传结构化标识（症候 ID），不传稿件原文。
    // §4-516 续：text_len 恒发；text_fp 仅 ≥200 字符且算得出时发（缺键 = 不可判）；失败不阻断。
    InteractionEventService.recordDiagnosed(
      sessionId,
      diagnosis.syndromes.map((s) => s.syndromeId).toList(),
      materialText: materialText,
    );
  }

  /// 私有 helper：构造诊断落库输入（两条路径共用，消除超长参数列表）。
  /// G10（2026-12-12）：归因键的 model / temperature 现从配置与 app_state 读实值。
  Future<DiagnosisInput> _buildDiagnosisInput({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? refType,
    required String? refId,
    bool isTeachingRound = false,
    String? chapterText,
  }) async {
    return DiagnosisInput(
      sessionId: sessionId,
      messageId: messageId,
      syndromes: diagnosis.syndromes.map((s) => s.toJson()).toList(),
      suggestedActions: diagnosis.suggestedActions,
      confidence: diagnosis.confidence,
      rootCauseAnalysis: diagnosis.rootCauseAnalysis,
      nextFocus: diagnosis.nextFocus,
      feedbackSummary: diagnosis.feedbackSummary,
      currentTeachingFocusId: diagnosis.currentTeachingFocusId,
      focusReason: diagnosis.focusReason,
      teachingMode: diagnosis.teachingMode?.value,
      targetRefType: refType,
      targetRefId: refId,
      isTeachingRound: isTeachingRound,
      chapterText: chapterText, // T-20261214-09 E1：只过内存，不落库/不加列/不进 prompt
      // ADR-0012（v50）：轮次级排除记录透传落库（ParsedDiagnosis.excluded 抄进 DiagnosisInput）。
      excluded: diagnosis.excluded,
      // v52（同指纹归组）：归因键。章哈希取**本轮实际送入的章正文**
      // （materialText）—— 归组要比的是「同一次测量」，输入变了就不是同一组。
      fingerprint: buildDiagnosisFingerprint(
        chapterText: chapterText,
        modelId: await _attributionKeyReader.modelId(),
        temperatureTier: await _attributionKeyReader.temperatureTier(),
      ),
    );
  }

  /// v52（同指纹归组）：落库后读一次归组读数，只打日志。
  /// 不产生新结论、不写库、不阻断主链：仓储没装配 / 读失败只记一行。
  /// 产品面（把「只出现一次的项」标成噪声）另立卡，不在本批偷做 UI。
  /// 读全量历史（含 replaced 旧行）：同章多轮的 stable/oneOff 靠多轮，不是只看有效行。
  Future<void> _reportFingerprintGroup(String sessionId) async {
    try {
      final rows = await _diagnosisRepo.listAllDiagnosisHistory(sessionId);
      final groups = groupDiagnoses(diagnosisRunsFrom(rows));
      if (groups.isEmpty) return;
      final top = groups.first;
      debugPrint(
        '[Fingerprint] key=${top.key} runs=${top.runCount} '
        'stable=${top.stable.length} one_off=${top.oneOff.length} '
        'complete=${top.attributionComplete}',
      );
    } catch (e, s) {
      _logSafeRun('同指纹归组读数', e, s);
    }
  }

  /// T-20261208-07 落库来源闸：本轮是否具备可诊断来源。
  ///
  /// 三源任一成立即放行；全空才拦。判定只看落库侧证据，不读 prompt。
  /// 优先级（强 → 弱；当前实现为纯 OR，优先级仅用于将来多源冲突归因）：
  ///   ① 会话绑定手稿/章节；② 会话挂载引用；③ 本轮材料文本（章节内容 /
  ///   章节全文 / 主引用对象）。用户本轮提问文本不计入源③。
  Future<bool> hasDiagnosisSource({
    required String sessionId,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required SendMessageOptions options,
  }) async {
    final session = await _sessionRepo.getSession(sessionId);
    final boundToBook =
        (session?.manuscriptId?.trim().isNotEmpty ?? false) ||
        (session?.chapterId?.trim().isNotEmpty ?? false);
    if (boundToBook) return true;

    final refs = await _referenceRepo.listReferences(sessionId);
    if (refs.isNotEmpty) return true;

    final materialText =
        (chapterContent?.trim().isNotEmpty ?? false) ||
        (options.chapterFullText?.trim().isNotEmpty ?? false);
    return materialText || primaryRef != null;
  }

  /// 仅重写某条消息的 content（来源闸被拦时把已落 assistant 行改成说明文案）。
  Future<void> replaceMessageContent(String messageId, String content) =>
      _sessionRepo.updateMessageContent(messageId, content);

  /// 步骤 9-10：解析 + 第二层后置校验 + Teacher 触发 + assistant 消息落库。
  /// 返回 parsed record（含 diagnosis / teacherResult / messageId / abort 标志）。
  Future<ParseAndPersistResult> parseAndPersist({
    required String sessionId,
    required String fullContent,
    required bool inDiagnosisBlock,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
    bool diagnosisOnly = false,
    // P0-1：directExplain 模式下，症候数 ≥ 阈值时跳过 Teacher 二次调用——
    // 全貌模式要求"列名不给改法、等学员选"，Teacher 独立 LLM 调用会抢先给改法。
    int? directExplainThreshold,
  }) async {
    final parsed = await _parseAndValidate(
      sessionId: sessionId,
      fullContent: fullContent,
      inDiagnosisBlock: inDiagnosisBlock,
      primaryRef: primaryRef,
      options: options,
    );
    final teacher = parsed.diagnosis != null
        ? await _triggerTeacherForDiagnosis(
            sessionId: sessionId,
            diagnosis: parsed.diagnosis!,
            chapterContent: chapterContent,
            options: options,
            callbacks: callbacks,
            diagnosisOnly: diagnosisOnly,
            directExplainThreshold: directExplainThreshold,
          )
        : (displayContent: '', teacher: null);
    return _persistParsedOutput(
      sessionId: sessionId,
      parsed: parsed,
      teacher: teacher,
      primaryRef: primaryRef,
      callbacks: callbacks,
    );
  }

  /// 私有 helper：解析 + 大纲/事实沉淀 + 二次校验 + 协议剥离（parseAndPersist 前段）。
  Future<_ParsedOutput> _parseAndValidate({
    required String sessionId,
    required String fullContent,
    required bool inDiagnosisBlock,
    required ReferenceItem? primaryRef,
    required SendMessageOptions options,
  }) async {
    final rawParse = _filterShortChain(_diagnosis.parseDiagnosis(fullContent));
    _logDiagnoseParse(rawParse);
    var displayContent = rawParse.displayContent;
    ParsedDiagnosis? diagnosis = rawParse.diagnosis;

    final factOutcome = await _persistContentArtifacts(
      sessionId: sessionId,
      fullContent: fullContent,
      primaryRef: primaryRef,
    );

    final validated = _validateDiagnosisBlock(
      fullContent: fullContent,
      rawParse: rawParse,
      displayContent: displayContent,
      diagnosis: diagnosis,
      attitude: options.attitude,
    );
    displayContent = validated.displayContent;
    diagnosis = validated.diagnosis;

    // ADR-C105 A1 / N6：协议层三项（剥离 / GenUI / 训练判定）聚合为一处。
    final protocol = _resolveProtocolLayer(fullContent, displayContent);
    displayContent = protocol.displayContent;

    // B1：诊断成败记录 · A2：解析侧原因随计数落日志。
    await _recordOutcomeFromParse(
      sessionId,
      rawParse: rawParse,
      diagnosis: diagnosis,
      attempted: inDiagnosisBlock,
      failureContent: fullContent,
    );

    return (
      displayContent: displayContent,
      diagnosis: diagnosis,
      genuiComponents: protocol.genuiComponents,
      factCount: factOutcome.count,
      factManuscriptId: factOutcome.manuscriptId,
      trainingResult: protocol.trainingResult,
    );
  }

  /// 步骤9 解析日志（R-019 真分解：从 `_parseAndValidate` 抽出，零行为变更）。
  void _logDiagnoseParse(ParseResult rawParse) {
    debugPrint(
      '[ChatService] 步骤9: parseDiagnosis | displayContent 长度=${rawParse.displayContent.length} | diagnosis=${rawParse.diagnosis != null ? "有(${rawParse.diagnosis!.syndromes.length} 症候)" : "无"}'
      '${diagnosisDropLog(rawParse)}',
    );
  }

  /// V3 埋点（ADR-0005）：出块事件登记（条数 + 症候 ID）。
  ///
  /// 这是判读口径「质疑数 / 出块条数」的**分母**，落在解析成功之后 ——
  /// 解析失败的轮次对分母贡献 0 条，且无从取 ID（不登记）。
  /// R-019：从 `_parseAndValidate` 抽出（内联会使该函数 49→58 行超限），
  /// 抽的是独立职责 + 独立失败模式（观测旁路），非机械切分。
  void _recordBlockEmittedSignal(
    ParsedDiagnosis? diagnosis, {
    required bool inDiagnosisBlock,
  }) {
    if (!inDiagnosisBlock || diagnosis == null) return;
    kSharedDiagnosisSignalMonitor.recordBlockEmitted(
      itemCount: diagnosis.syndromes.length,
      syndromeIds: diagnosis.syndromes.map((s) => s.syndromeId).toList(),
    );
  }

  /// 协议层三项 Resolve（R-019 真分解；ADR-C105 A1 / N6）。
  ///
  /// 三项刻意**不同源**：
  /// - `displayContent` 剥离源 = 已清洗的展示文本；
  /// - `genuiComponents` / `trainingResult` 解析源 = **原始回复** `fullContent`
  ///   （此刻未受任何清洗/剥离影响，否则协议块被先剥掉就再也解析不出来）。
  ({
    String displayContent,
    List<GenUiComponent>? genuiComponents,
    TrainingResult? trainingResult,
  })
  _resolveProtocolLayer(String fullContent, String displayContent) {
    return (
      displayContent: _stripProtocolBlocks(displayContent),
      genuiComponents: _genUi.parseGenuiBlock(fullContent),
      trainingResult: parseTrainingProtocol(fullContent)?.result,
    );
  }

  /// 协议块剥离（R-019 真分解：协议块剥离聚合为一处）。
  ///
  /// ADR-C105 A1：新增 `[YS_TRAINING]`（此前完全未剥 ⇒ 模型协议块的原始 JSON
  /// 会直接进用户可见文本）。注意**另有一条落库链路**走
  /// `_persistOutlineAndStrip`（长文/分块），两处必须同步，否则只堵一个口。
  String _stripProtocolBlocks(String content) {
    var cleaned = stripOutlineBlock(content);
    cleaned = stripFactBlock(cleaned);
    cleaned = stripGenuiBlock(cleaned);
    cleaned = stripTrainingBlock(cleaned);
    // T-20261208-03：诊断协议块兜底剥离（与 _persistOutlineAndStrip 同步）。
    return stripDiagnosisBlock(cleaned);
  }

  /// 诊断展示内容 + Teacher 展示内容拼接（空段不加换行）。
  String _combineDisplayContent(_ParsedOutput parsed, _TeacherOutcome teacher) {
    final teacherDisplay = stripDiagnosisBlock(teacher.displayContent);
    return parsed.displayContent +
        (teacherDisplay.isNotEmpty ? '\n\n$teacherDisplay' : '');
  }

  /// 私有 helper：大纲实体 + 事实提取沉淀（parseAndPersist 前段）。
  /// C78 批次3：返回事实提取结果（净新增条数 + 作品ID，FR-10）。
  Future<({int count, String? manuscriptId})> _persistContentArtifacts({
    required String sessionId,
    required String fullContent,
    required ReferenceItem? primaryRef,
  }) async {
    await _diagnosisCommitter.applyOutlineEntitiesFromContent(
      sessionId: sessionId,
      fullContent: fullContent,
      primaryRef: primaryRef,
    );
    return _diagnosisCommitter.applyFactExtractionFromContent(
      sessionId: sessionId,
      fullContent: fullContent,
      primaryRef: primaryRef,
    );
  }

  /// 私有 helper：诊断块 JSON 二次校验（parseAndPersist 前段）。
  ({String displayContent, ParsedDiagnosis? diagnosis})
  _validateDiagnosisBlock({
    required String fullContent,
    required ParseResult rawParse,
    required String displayContent,
    required ParsedDiagnosis? diagnosis,
    required AttitudeLevel attitude,
  }) {
    if (diagnosis != null) {
      final startIndex = fullContent.indexOf(kDiagnosisStart);
      final endIndex = fullContent.indexOf(
        kDiagnosisEnd,
        startIndex + kDiagnosisStart.length,
      );
      if (startIndex != -1 && endIndex != -1) {
        final jsonStr = fullContent
            .substring(startIndex + kDiagnosisStart.length, endIndex)
            .trim();
        try {
          final rawJson = jsonDecode(jsonStr) as Map<String, dynamic>;
          final validation = _diagnosis.validateDiagnosisOutput(
            rawParse.displayContent,
            rawJson,
            attitude: attitude,
          );
          return (
            displayContent: validation.displayContent,
            diagnosis: validation.diagnosis,
          );
        } catch (e, s) {
          _logSafeRun('JSON 解析失败沿用 rawParse', e, s);
        }
      }
    }
    return (displayContent: displayContent, diagnosis: diagnosis);
  }

  /// 私有 helper：Diagnosis → Teacher 条件触发（C3，parseAndPersist 中段）。
  Future<_TeacherOutcome> _triggerTeacherForDiagnosis({
    required String sessionId,
    required ParsedDiagnosis diagnosis,
    required String? chapterContent,
    required SendMessageOptions options,
    required SendMessageCallbacks callbacks,
    required bool diagnosisOnly,
    int? directExplainThreshold,
  }) async {
    String teacherDisplayContent = '';
    TeacherResult? teacherResult;
    // P0-1：全貌呈现模式（症候数 ≥ directExplainThreshold）下，本轮只列名+问先动哪个，
    // 不触发 Teacher 给改法——等学员下一轮选定症候（userFocusOverride）后再展开。
    final inDirectExplain =
        directExplainThreshold != null &&
        diagnosis.syndromes.length >= directExplainThreshold;
    if (shouldTriggerTeacherForDiagnosis(diagnosis.syndromes) &&
        !diagnosisOnly &&
        !inDirectExplain) {
      // 批次 D-Stage：Teacher 阶段开始 → UI 切换到「正在生成教学建议…」，
      // 避免「回复显示完但界面仍在等待」被误判为卡住（两段式流透明化）。
      callbacks.onTeacherPhase?.call(true);
      try {
        final teacherStream = await callTeacherStream(
          _llmClient,
          TeacherDiagnosisInput(
            diagnosis: diagnosis,
            chapterContent: chapterContent ?? '',
          ),
          callbacks.onStream,
          cancelToken: options.cancelToken,
        );
        // callTeacherStream 内部吞掉取消异常（返回空结果），故在此显式检查
        // token 状态：暂停语义 = 诊断已完成、教学建议被中止（不冒泡 onCancelled）
        _notifyTeacherCancelledIfNeeded(options, callbacks);
        teacherDisplayContent = teacherStream.displayContent;
        teacherResult = teacherStream.teacher;
      } catch (e, s) {
        // 兜底：若 callTeacherStream 未来改为抛出，取消仍能被识别
        _notifyTeacherCancelledIfNeeded(options, callbacks);
        _logSafeRun('Teacher 失败不影响 Diagnosis 已有输出', e, s);
      } finally {
        callbacks.onTeacherPhase?.call(false);
      }
    }
    return (displayContent: teacherDisplayContent, teacher: teacherResult);
  }

  /// Teacher 取消通知（R-019 真分解：ADR-C112 ⑤）。
  ///
  /// try / catch **两条路径的触发条件逐字符相同**，故合并为一处：
  /// - try 内：`callTeacherStream` 吞掉取消异常（返回空结果）后显式检查；
  /// - catch 内：兜底（若 `callTeacherStream` 未来改为抛出，取消仍能被识别）。
  void _notifyTeacherCancelledIfNeeded(
    SendMessageOptions options,
    SendMessageCallbacks callbacks,
  ) {
    if (options.cancelToken?.isCancelled ?? false) {
      callbacks.onTeacherCancelled?.call();
    }
  }

  /// 私有 helper：combinedContent + 空响应判真 + 写消息（parseAndPersist 后段）。
  Future<ParseAndPersistResult> _persistParsedOutput({
    required String sessionId,
    required _ParsedOutput parsed,
    required _TeacherOutcome teacher,
    required ReferenceItem? primaryRef,
    required SendMessageCallbacks callbacks,
  }) async {
    final combinedContent = _combineDisplayContent(parsed, teacher);
    final resolved = await _resolveFinalAssistantContent(
      sessionId: sessionId,
      combinedContent: combinedContent,
      diagnosis: parsed.diagnosis,
      primaryRef: primaryRef,
    );
    if (resolved.aborted) {
      debugPrint('[ChatService] 步骤10: combinedContent 为空，触发 onError');
      callbacks.emitError('AI 返回为空', kDiagnosisFailureLlmCallFailed);
      return _abortedResult(
        displayContent: parsed.displayContent,
        diagnosis: parsed.diagnosis,
        teacherResult: teacher.teacher,
        genuiComponents: parsed.genuiComponents,
        trainingResult: parsed.trainingResult,
      );
    }
    final messageId = await _sessionRepo.addMessage(
      sessionId,
      'assistant',
      resolved.assistantContent,
    );
    debugPrint(
      '[ChatService] 步骤10: assistant 消息已写入 | messageId=$messageId | contentLen=${resolved.assistantContent.length}${resolved.receiptNote}',
    );
    // C78 批次3（FR-10）：messageId 已知 → 登记批次提示卡（内存态）
    _notifyFactBatch(
      messageId: messageId,
      count: parsed.factCount,
      manuscriptId: parsed.factManuscriptId,
    );
    return (
      aborted: false,
      displayContent: parsed.displayContent,
      diagnosis: parsed.diagnosis,
      teacherResult: teacher.teacher,
      messageId: messageId,
      finalContent: resolved.finalContent,
      genuiComponents: parsed.genuiComponents,
      trainingResult: parsed.trainingResult,
    );
  }

  /// 私有 helper：空响应判真故障 + 回执（parseAndPersist 后段）。
  Future<
    ({
      bool aborted,
      String finalContent,
      String assistantContent,
      String receiptNote,
    })
  >
  _resolveFinalAssistantContent({
    required String sessionId,
    required String combinedContent,
    required ParsedDiagnosis? diagnosis,
    required ReferenceItem? primaryRef,
  }) async {
    // S4b：判真同时记下保存物计数，供占位文案分型（诊断块优先于大纲实体）
    final validity = await _resolveEmptyContentValidity(
      combinedContent: combinedContent,
      diagnosis: diagnosis,
      primaryRef: primaryRef,
    );
    if (validity.isEmptyContent && !validity.treatAsValid) {
      return (
        aborted: true,
        finalContent: '',
        assistantContent: '',
        receiptNote: '',
      );
    }
    final finalContent = validity.isEmptyContent
        ? _emptyContentPlaceholder(
            syndromeCount: validity.syndromeCount,
            entityCount: validity.entityCount,
          )
        : combinedContent;
    // S4b：升级占位文案显式含「已保存」声明——诊断落库（本回合）或大纲
    // 实体已持久化（treatAsValid 判真依据即实体计数 > 0）均属事实，回执
    // 如实登记，防止 ReplyReceiptGuard 把「已保存」误降级为「建议保存」。
    final performedActions = <ReceiptAction>{
      if (diagnosis != null || validity.entityCount != null)
        ReceiptAction.saved,
    };
    final receiptResult = ReplyReceiptGuard.sanitize(
      finalContent,
      receipts: performedActions,
    );
    final note = receiptResult.status == ReceiptStatus.humanReviewPending
        ? ' | 回执降级: ${receiptResult.downgraded.map((a) => a.claimPhrase).join('、')}'
        : '';
    return (
      aborted: false,
      finalContent: finalContent,
      assistantContent: receiptResult.text,
      receiptNote: note,
    );
  }

  /// 空响应判真判定（R-019 拆出）：combinedContent 为空时按既有判据
  /// 判定 treatAsValid，并带回保存物计数（诊断块 → 症候数；仅大纲实体
  /// → 实体数）。非空正文直接返回 isEmptyContent=false，零行为变更。
  Future<
    ({
      bool isEmptyContent,
      bool treatAsValid,
      int? syndromeCount,
      int? entityCount,
    })
  >
  _resolveEmptyContentValidity({
    required String combinedContent,
    required ParsedDiagnosis? diagnosis,
    required ReferenceItem? primaryRef,
  }) async {
    final isEmptyContent = combinedContent.trim().isEmpty;
    if (!isEmptyContent) {
      return (
        isEmptyContent: false,
        treatAsValid: false,
        syndromeCount: null,
        entityCount: null,
      );
    }
    if (diagnosis != null) {
      return (
        isEmptyContent: true,
        treatAsValid: true,
        syndromeCount: diagnosis.syndromes.length,
        entityCount: null,
      );
    }
    if (_ensureOutlineService() != null && primaryRef?.refType == 'chapter') {
      final c = await _readOutlineEntityCount(primaryRef!.refId);
      if (c > 0) {
        return (
          isEmptyContent: true,
          treatAsValid: true,
          syndromeCount: null,
          entityCount: c,
        );
      }
    }
    return (
      isEmptyContent: true,
      treatAsValid: false,
      syndromeCount: null,
      entityCount: null,
    );
  }

  /// 私有 helper：空响应中止结果（parseAndPersist 后段）。
  ParseAndPersistResult _abortedResult({
    required String displayContent,
    required ParsedDiagnosis? diagnosis,
    required TeacherResult? teacherResult,
    required List<GenUiComponent>? genuiComponents,
    required TrainingResult? trainingResult,
  }) {
    return (
      aborted: true,
      displayContent: displayContent,
      diagnosis: diagnosis,
      teacherResult: teacherResult,
      messageId: '',
      finalContent: '',
      genuiComponents: genuiComponents,
      trainingResult: trainingResult,
    );
  }

  /// 步骤 11：诊断提交 + Teacher suggestion + GenUI 卡片。
  Future<void> commitDiagnosisAndSuggestions({
    required String sessionId,
    required ParsedDiagnosis? diagnosis,
    required String messageId,
    required ReferenceItem? primaryRef,
    required TeacherResult? teacherResult,
    required bool rapidFire,
    required bool flowBypassed,
    required List<GenUiComponent>? genuiComponents,
    String? materialText,
  }) async {
    // B-1：GenUI 卡片插入
    await _insertGenuiCardIfAny(sessionId, genuiComponents);

    // 11：诊断提交 + 阶段迁移 + 诊断结果卡 + 风格画像
    if (diagnosis != null) {
      // C126：teacherResult != null（Teacher 二次流）⇒ status='pending'（全量，不做 NO_OP），否则 confirmed。
      await _runDiagnosisCommitSequence(
        sessionId: sessionId,
        diagnosis: diagnosis,
        messageId: messageId,
        refType: primaryRef?.refType,
        refId: primaryRef?.refId,
        isTeachingRound: teacherResult != null,
        materialText: materialText,
        advice: _teacherAdviceText(teacherResult),
      );
    }

    // Teacher suggestion 写入（两路径复用）
    if (teacherResult != null) {
      await _persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: teacherResult,
        messageId: messageId,
        diagnosis: diagnosis,
        rapidFire: rapidFire,
        flowBypassed: flowBypassed,
      );
    }
  }

  /// 私有 helper：GenUI 卡片插入（失败不阻断）。
  Future<void> _insertGenuiCardIfAny(
    String sessionId,
    List<GenUiComponent>? genuiComponents,
  ) async {
    if (genuiComponents == null || genuiComponents.isEmpty) return;
    try {
      await insertGenuiCard(
        _sessionRepo,
        sessionId,
        GenuiCardPayload(components: genuiComponents),
      );
    } catch (e, s) {
      _logSafeRun('GenUI 卡片插入失败不阻断主流程', e, s);
    }
  }

  /// 私有 helper：风格画像落库（失败不阻断）。
  Future<void> _persistStyleProfileIfAny(
    String sessionId,
    WritingStyleProfile? styleProfile,
  ) async {
    if (styleProfile == null) return;
    try {
      await _studentModelRepo.updateStyleProfile(sessionId, styleProfile);
    } catch (e, s) {
      _logSafeRun('风格画像落库失败不阻断主流程', e, s);
    }
  }

  /// 私有 helper：Teacher suggestion 落库 + 卡片。
  Future<void> _persistTeacherSuggestionIfAny({
    required String sessionId,
    required TeacherResult teacherResult,
    required String messageId,
    required ParsedDiagnosis? diagnosis,
    required bool rapidFire,
    required bool flowBypassed,
  }) async {
    try {
      final suggestionId = await persistTeacherSuggestion(
        _teacherSuggestionRepo,
        teacherResult,
        sessionId,
        messageId,
        'diagnosis',
        isRapidFire: rapidFire,
      );
      if (suggestionId != null && !flowBypassed) {
        await _insertTeacherSuggestionCard(
          sessionId: sessionId,
          teacherResult: teacherResult,
          suggestionId: suggestionId,
          diagnosis: diagnosis,
        );
      }
    } catch (e, s) {
      _logSafeRun('Teacher suggestion 落库失败', e, s);
    }
  }

  /// 教练建议文案：取 Teacher 二次流自然语言；空串 / null ⇒ null（建议段不渲染）。
  String? _teacherAdviceText(TeacherResult? teacherResult) {
    final text = teacherResult?.naturalLanguage.trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// T-20261207-11：诊断收尾入口自动轻观察。服务内部已短路（无仓储 / 无原文 /
  /// 同 messageId 已有记录）并吞掉观察侧异常；此处再加一层兜底 try/catch，
  /// 即使服务层意外逃逸也不截断诊断落库序列（AC2 不阻断）。
  Future<void> _runEntryObservation({
    required String sessionId,
    required String messageId,
    required String? materialText,
    String? refType,
    String? refId,
  }) async {
    try {
      await DiagnosisEntryObservationService(
        llmClient: _llmClient,
        observationRepo: _editorObservationRepo,
      ).runOnce(
        sessionId: sessionId,
        messageId: messageId,
        materialText: materialText,
        targetRefType: refType,
        targetRefId: refId,
      );
    } catch (e, s) {
      _logSafeRun('诊断入口自动轻观察兜底跳过', e, s);
    }
  }

  /// 摘要卡剧情层快照：按本轮时间窗取观察（跨轮不串），区分无数据 / 有数据。
  ///
  /// 仓储未装配 / 窗口内无记录 ⇒ 无数据快照（不抛、不阻断主流程）。
  Future<SummaryObservationSnapshot> _summaryObservationSnapshot({
    required String sessionId,
    required String messageId,
    String? chapterText,
    String? outlineMaterial,
  }) async {
    return SummaryObservationReader(
      observationRepo: _editorObservationRepo,
      diagnosisRepo: _diagnosisRepo,
    ).readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
      chapterText: chapterText,
      outlineText: outlineMaterial,
    );
  }

  /// 私有 helper：插入诊断摘要卡（批 1；明细迁入详情面板）。
  Future<void> _insertDiagnosisSummaryCard({
    required String sessionId,
    required ParsedDiagnosis diagnosis,
    required String messageId,
    String? advice,
    DiscoverySectionCard? discovery,
    String? chapterText,
  }) async {
    try {
      final outlineMaterial = await _outlineMaterialReader.read(sessionId);
      final snapshot = await _summaryObservationSnapshot(
        sessionId: sessionId,
        messageId: messageId,
        chapterText: chapterText,
        outlineMaterial: outlineMaterial,
      );
      final chapterTitle = await _resolveChapterTitle(sessionId);
      // 第 14 处读点同链（2026-12-14）：用户已移除的症候不上摘要卡。
      // 与收口卡 `_buildDiff`、注册表读侧 13 处同口径（`removed_at IS NULL`）；
      // 只影响上屏，不改变落库的模型原话（ADR-C67 口径不动）。
      final removedIds = await _diagnosisRepo.removedSyndromeIds(sessionId);
      final diagEff = dropRemovedSyndromes(diagnosis, removedIds);
      final reviewed = await resolveCards(messageId, diagEff, chapterText);
      final payload = _summaryPayloadBuilder.build(
        diagnosisId: messageId,
        diagnosis: diagEff,
        snapshot: snapshot,
        chapterTitle: chapterTitle,
        reviewed: reviewed,
        advice: advice,
        discovery: discovery,
      );
      await insertDiagnosisSummaryCard(_sessionRepo, sessionId, payload);
    } catch (e, s) {
      _logSafeRun('诊断摘要卡插入失败不阻断主流程', e, s, messageId);
    }
  }

  /// 解析会话所属章节标题；失败 / 无章节 ⇒ null（不阻断卡片插入，详情标题回退字面）。
  /// 章节 ID 取自主引用（refType='chapter' 的 refId）；读库失败静默置空。
  Future<String?> _resolveChapterTitle(String sessionId) async {
    try {
      final ref = await _resolvePrimaryRef(sessionId);
      final chapterId = ref.refType == 'chapter' ? ref.refId : null;
      if (chapterId == null || chapterId.isEmpty) return null;
      final chapter = await _chapterRepo.getChapter(chapterId);
      final title = chapter?.title.trim();
      return (title == null || title.isEmpty) ? null : title;
    } catch (e, s) {
      _logSafeRun('章节标题解析失败，详情标题回退默认', e, s);
      return null;
    }
  }

  /// 私有 helper：插入 Teacher 建议卡片（保持 ≤ 50 行）。
  Future<void> _insertTeacherSuggestionCard({
    required String sessionId,
    required TeacherResult teacherResult,
    required String suggestionId,
    required ParsedDiagnosis? diagnosis,
  }) async {
    final payload = buildSuggestionPayload(
      suggestionId: suggestionId,
      teacherResult: teacherResult,
      diagnosis: diagnosis,
    );
    try {
      await insertTeacherSuggestionCard(_sessionRepo, sessionId, payload);
    } catch (e, s) {
      _logSafeRun('建议卡片插入失败不阻断主流程', e, s);
    }
  }

  /// 步骤 11（FEEDBACK）：训练结果解析 + teaching_history 写入 +
  /// 训练后 FSM 重评估 + 达标卡插入 + training_results 持久化。
  ///
  /// 【C130 G13 已知限制】回退判定的结构化字段在判定点不可得：`trainingResult`
  /// 即本函数唯一的结构化源，= _resolveProtocolLayer 对 fullContent 跑的
  /// parseTrainingProtocol(fullContent)?.result。其为 null ⇒ 上游对原始协议块的
  /// 结构化解析已返回 null（无 [YS_TRAINING] 块 / 块存在但 result 非法），此刻
  /// 不存在有效结构化判定；作用域内也无 diagnosis_results 行或原始块文本可借，
  /// 故回退只能读 displayContent，属如实降级。
  /// 粒度局限：displayContent 已剥协议块 ⇒ 回退 _diagnosis.parseTrainingResult
  /// (displayContent) 的 Tier 1（协议块解析）必 null，实际只走 Tier 2 固定关键词
  /// 表做粗粒度子串匹配，读不到模型结构化自述，粒度偏粗、可能与真实判定有偏差。
  /// displayContent 此处仅用于粗粒度回退判定与展示 / 落库，不承载结构化语义。
  /// （回传 fullContent 重解析无增益——上游已解析且同为 null；本批不扩参、
  /// 不改上游协议解析结构。）
  Future<void> handleTrainingResult({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String displayContent,
    required String userContent,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required SendMessageCallbacks callbacks,

    /// ADR-C105 A1：`[YS_TRAINING]` 协议块的模型自主判定（由 fullContent 解析）。
    /// 非 null ⇒ 以模型判定为准；null ⇒ 回退关键词表（见下）。
    required TrainingResult? trainingResult,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    if (currentSubphase != TeachingSubphase.feedback) return;

    // ADR-C105 A1：协议优先；协议缺失/非法时回退关键词表。
    // 【C130 G13】回退判定的结构化字段在本点不可得，读 displayContent 为如实降级；
    // 数据可得性与粒度局限详见本函数 doc 注释「G13 已知限制」。
    final resolvedResult =
        trainingResult ?? _diagnosis.parseTrainingResult(displayContent);
    // ★ T-20261202-06 / T-20261205-05：解析不出结果 ≠ 用户没练；原实现直接 return 会把 TH/TR 落库、
    //   training_completed、onTrainingResult 一并静默丢弃，现改为带 reject 码留痕（TrainingDropTrace）。
    if (resolvedResult == null) {
      TrainingDropTrace.record(sessionId, displayContent);
    } else {
      await _recordTrainingFeedback(
        sessionId: sessionId,
        trainingSyndromeId: trainingSyndromeId,
        activeProblems: activeProblems,
        userContent: userContent,
        displayContent: displayContent,
        trainingResult: resolvedResult,
        selfAssessment: selfAssessment,
      );
      callbacks.onTrainingResult?.call(resolvedResult);
    }
    // 防 feedback 残留
    try {
      await _stateRepo.updateSubphase(sessionId, null);
    } catch (e, s) {
      _logSafeRun('训练轮终结重置子阶段失败', e, s);
    }
  }

  /// 训练反馈写入顺序：TH → TR（含本轮自评）→ FSM 重评估。
  Future<void> _recordTrainingFeedback({
    required String sessionId,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required String userContent,
    required String displayContent,
    required TrainingResult trainingResult,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    try {
      if (trainingSyndromeId != null) {
        await _studentModelRepo.appendTeachingHistory(sessionId, {
          'type': 'training',
          'syndromeId': trainingSyndromeId,
          'result': trainingResult.value,
          'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'sessionId': sessionId,
        });
      }
      // X-041c：training_results 落库
      if (_trainingResultRepo != null && trainingSyndromeId != null) {
        await _persistTrainingResult(
          sessionId: sessionId,
          trainingSyndromeId: trainingSyndromeId,
          userContent: userContent,
          displayContent: displayContent,
          trainingResult: trainingResult,
          selfAssessment: selfAssessment,
        );
      }
      if (trainingSyndromeId != null) {
        await _reevaluateTeachingState(
          sessionId: sessionId,
          trainingSyndromeId: trainingSyndromeId,
          activeProblems: activeProblems,
        );
      }
    } catch (e, s) {
      _logSafeRun('训练记录写入失败', e, s);
    }
  }

  /// FSM 重评估 + 达标分支插入阶段总结卡。
  /// G14：activeProblems 是 send 快照；其中已无该症候时不重评估、不插卡。
  Future<void> _reevaluateTeachingState({
    required String sessionId,
    required String trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
  }) async {
    try {
      final problem = activeProblems
          .where((p) => p.syndromeId == trainingSyndromeId)
          .firstOrNull;
      if (problem == null) return;
      final reEvalInput = await buildTrainingInputForActiveSyndrome(
        _studentModelRepo,
        sessionId,
        trainingSyndromeId,
        ActiveProblemMeta(
          currentSeverity: Severity.fromString(problem.severity) ?? Severity.l2,
        ),
        diagnosisRepo: _diagnosisRepo,
      );
      if (reEvalInput == null) return;
      final reEvalSummary = buildEvaluationSummary(
        trainingSyndromeId,
        reEvalInput,
      );
      if (reEvalSummary.teachingState == reEvalInput.teachingState ||
          (reEvalSummary.teachingState == TeachingState.mastered &&
              !await _masteryGate.canMaster(sessionId, trainingSyndromeId))) {
        return;
      }
      await _diagnosisRepo.updateTeachingState(
        sessionId,
        trainingSyndromeId,
        reEvalSummary.teachingState.value,
      );
      if (reEvalSummary.teachingState != TeachingState.mastered) return;
      await _resolveAndSummarizeMastered(
        sessionId: sessionId,
        syndromeId: trainingSyndromeId,
        syndromeName: problem.syndromeName,
        totalCount: reEvalInput.passRateInput.totalCount,
      );
    } catch (e, s) {
      _logSafeRun('重评估失败不阻断主流程', e, s);
    }
  }

  Future<void> _resolveAndSummarizeMastered({
    required String sessionId,
    required String syndromeId,
    required String syndromeName,
    required int totalCount,
  }) async {
    try {
      await _diagnosisRepo.resolveSyndromesBatch(sessionId, [syndromeId]);
    } catch (e, s) {
      _logSafeRun('重评估resolveSyndromesBatch', e, s);
    }
    await _messageInjector.insertPhaseSummaryOnMastered(
      sessionId,
      syndromeId,
      syndromeName,
      totalCount,
    );
  }

  /// 私有 helper：training_results 持久化（带 suggestion 追溯）。
  Future<void> _persistTrainingResult({
    required String sessionId,
    required String trainingSyndromeId,
    required String userContent,
    required String displayContent,
    required TrainingResult trainingResult,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    String? tracedSuggestionId;
    String tracedTaskType = 'rewrite';
    try {
      final latestSuggestion = await _teacherSuggestionRepo
          .getLatestActiveBySyndrome(sessionId, trainingSyndromeId);
      if (latestSuggestion != null) {
        tracedSuggestionId = latestSuggestion.id;
        tracedTaskType = latestSuggestion.taskType;
      }
    } catch (e, s) {
      _logSafeRun('suggestion 追溯失败 fallback', e, s);
    }
    try {
      await _trainingResultRepo!.insertTrainingResult(
        InsertTrainingResultParams(
          sessionId: sessionId,
          syndromeId: trainingSyndromeId,
          suggestionId: tracedSuggestionId,
          taskType: tracedTaskType,
          userContent: userContent,
          result: trainingResult.value,
          feedback: {'displayContent': displayContent},
          selfAssessment: selfAssessment,
        ),
      );
    } catch (e, s) {
      _logSafeRun('training_results 持久化失败', e, s);
    }
  }

  // K-9 公开 API 仅 commitDiagnosisFromContent 由 widget 端调用
  // （lib/widgets/chat_diagnosis_controller.dart）；ChatService 内部消费 parseAndPersist
  // / commitDiagnosisAndSuggestions / handleTrainingResult 三步走。
  @visibleForTesting
  Type get k9Surface => DiagnosisFlowHandler;

  /// 硬兜底：prompt 层软过滤后，AI 仍可能报索引表外/已禁用症候——这里剥掉。
  /// [extraExcluded] 仅供**单章短链**传入（merge/跨章路径不传，P022 保留）。
  ParseResult _filterDisabled(
    ParseResult r, {
    Set<String> extraExcluded = const {},
  }) {
    if (disabledSyndromeIds.isEmpty && extraExcluded.isEmpty) return r;
    return filterExcludedSyndromes(r, {
      ...disabledSyndromeIds,
      ...extraExcluded,
    });
  }

  /// 单章短链专用：并入「单章不可判（P022）+ 前提层不可诊（P031）」。
  /// merge 路径（`commitDiagnosisFromContent`）**不得**调用本方法。
  ParseResult _filterShortChain(ParseResult r) =>
      _filterDisabled(r, extraExcluded: kShortChainExcludedSyndromeIds);
}

/// 纯函数：按排除集剥掉症候（短链与 merge 的差异只在调用点是否传入单章排除集）。
@visibleForTesting
ParseResult filterExcludedSyndromes(ParseResult r, Set<String> excluded) {
  final d = r.diagnosis;
  if (excluded.isEmpty || d == null) return r;
  final kept = dropRemovedSyndromes(d, excluded);
  if (identical(kept, d)) return r;
  return ParseResult(displayContent: r.displayContent, diagnosis: kept);
}

/// 纯函数：把指定 id 的症候从诊断里剥掉（无可剥 ⇒ 原对象返回，便于 `identical` 判等）。
///
/// 两处消费方共用同一份字段搬运：① [filterExcludedSyndromes]（硬排除集：
/// 单章不可判 / 前提层不可诊）；② 摘要卡上屏前的 `removed_at` 剔除
/// （2026-12-14 第 14 处读点同链）。字段列表在这里只写一遍，新增 `ParsedDiagnosis`
/// 字段时漏抄会让两处同时红（夹具对拍），不会只错一处。
ParsedDiagnosis dropRemovedSyndromes(
  ParsedDiagnosis d,
  Set<String> removedIds,
) {
  if (removedIds.isEmpty) return d;
  final kept = d.syndromes
      .where((s) => !removedIds.contains(s.syndromeId))
      .toList();
  if (kept.length == d.syndromes.length) return d;
  return ParsedDiagnosis(
    syndromes: kept,
    suggestedActions: d.suggestedActions,
    confidence: d.confidence,
    rootCauseAnalysis: d.rootCauseAnalysis,
    nextFocus: d.nextFocus,
    feedbackSummary: d.feedbackSummary,
    suggestedPhase: d.suggestedPhase,
    suggestedBeginnerLevel: d.suggestedBeginnerLevel,
    teachingMode: d.teachingMode,
    currentTeachingFocusId: d.currentTeachingFocusId,
    focusReason: d.focusReason,
    styleProfile: d.styleProfile,
    overall: d.overall,
  );
}
