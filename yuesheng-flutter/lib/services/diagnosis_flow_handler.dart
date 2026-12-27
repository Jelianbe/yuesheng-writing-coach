// ─────────────────────────────────────────────────────────────
// DiagnosisFlowHandler — 诊断流编排器（独立类）
//
// ADR-C74 批次 K-9 拆分重构产物（迁入史；当前职责面见下条现状披露）。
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
// 关键不变量：
//   - chatServiceProvider 注入本类实例；ChatService 改为委派
//   - 与 MessageInjector（K-7）/ DiagnosisCommitter（K-1 ~ K-5）同源同构
//   - X-025-ARCH 教训：必须是「独立类 + DI」模式，不可用 extension 拆分
// ─────────────────────────────────────────────────────────────

// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'dart:async';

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
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import 'package:writingcoach/services/chat_training_parser.dart'
    show parseTrainingProtocol;
import 'package:writingcoach/services/diagnosis_card_persistence.dart';
import 'package:writingcoach/services/diagnosis_block_schema_validate.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_attribution_key.dart';
import 'package:writingcoach/services/diagnosis_drop_log.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_backfill.dart';
import 'package:writingcoach/services/diagnosis_training_feedback.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/diagnosis_outline_material.dart';
import 'package:writingcoach/services/diagnosis_read_prefetch.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/cross_chapter_ledger_reader.dart';
import 'package:writingcoach/services/diagnosis_run_store.dart';
import 'package:writingcoach/services/diagnosis_save_gap.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show ParseResult, stripDiagnosisBlock;
import 'package:writingcoach/services/diagnosis_service.dart';
import 'package:writingcoach/services/diagnosis_source.dart';
import 'package:writingcoach/services/diagnosis_outcome.dart';
// S3（T-20261108-02 · R-027 已批）：出口三折叠条 payload 随诊断卡落库
import 'package:writingcoach/services/discovery_card_payload.dart';
// V3 埋点（ADR-0005）：出块事件 = 假报判读口径的分母，必须在解析成功处登记
import 'package:writingcoach/services/diagnosis_signal_monitor.dart';
import 'package:writingcoach/services/protocol_block_strip.dart'
    show stripAllProtocolBlocks;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/blocking_layer_gate.dart'
    show bypassDirectExplain, commitOrObserveCognitive, teacherGatePasses;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show insertDiagnosisSummaryCard;
import 'package:writingcoach/services/summary_observation_reader.dart'
    show SummaryObservationReader, SummaryObservationSnapshot;
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/outline_service.dart';
import 'package:writingcoach/services/p0_verify/anchor_probe.dart';
import 'package:writingcoach/services/reply_receipt_guard.dart';
import 'package:writingcoach/services/sse_bad_frame_trace.dart'
    show shouldAbortEmptyContent;
import 'package:writingcoach/services/syndrome_knowledge_base.dart'
    show kShortChainExcludedSyndromeIds, kNonDiagnosableSyndromeIds;
import 'package:writingcoach/services/syndrome_quote_marking.dart';
import 'package:writingcoach/services/interaction_event_service.dart'
    show InteractionEventService;
import 'package:writingcoach/services/teacher_service.dart'
    show TeacherDiagnosisInput, callTeacherStream;
import 'package:writingcoach/services/teacher_validator.dart'
    show TeacherResult;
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
  /// 从原始回复（fullContent）解析**，与 `displayContent`（已剥协议块）无关。
  TrainingResult? trainingResult,

  /// 关6 排查：原始回复里**出现过** `[YS_TRAINING]` 标签吗（与 trainingResult
  /// 分开：块在、字段非法时两者皆空，只靠丢弃日志分不出「没输出」与「输出非法」）。
  bool hadTrainingProtocolBlock,
});

/// K-9 中间结果：解析 + 校验 + 协议剥离后的诊断输出。
/// C78 批次3：factCount / factManuscriptId = 本轮净新增人物断言（FR-10）。
typedef _ParsedOutput = ({
  String displayContent,
  ParsedDiagnosis? diagnosis,
  List<GenUiComponent>? genuiComponents,
  int factCount,
  String? factManuscriptId,

  /// ADR-C105 A1：协议块模型判定（剥协议块前、从 fullContent 解析）。
  TrainingResult? trainingResult,
  bool hadTrainingProtocolBlock, // 关6 排查：块是否出现过（只进丢弃日志摘要）
});

/// S4b（R6，Q1 甲）：空正文判真（treatAsValid）时的升级占位文案，替换病根文案
/// 「诊断完成。」——后者把「正常零点评」与「输出故障」压成一个笼统说法。
///
/// 按保存物分型（diagnosis 优先于大纲实体）：有诊断块 → `诊断数据已保存（N 条症候）`；
/// 仅有大纲实体 → `大纲实体已保存（N 条）`；两者都必带「缺文字点评 / 临时故障」。
/// 硬约束（PRD §6.2）：①两件事齐说；②无「失败/错误」全盘否定措辞；③教学语气。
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

  /// T-20261224-01：摘要行回填落库成功通知回调（messageId, sessionId）。
  /// 服务层不 import providers；上层装配注入，事件经回调交到 provider 层置脏。
  final void Function(String messageId, String sessionId)? _onSummaryApplied;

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

  /// T-20261215-04 批 3：训练轮反馈协作者（独立类 + 构造注入，行为逐字等价）。
  late final DiagnosisTrainingFeedback _trainingFeedback =
      DiagnosisTrainingFeedback(
        diagnosis: _diagnosis,
        stateRepo: _stateRepo,
        studentModelRepo: _studentModelRepo,
        diagnosisRepo: _diagnosisRepo,
        messageInjector: _messageInjector,
        teacherSuggestionRepo: _teacherSuggestionRepo,
        trainingResultRepo: _trainingResultRepo,
        masteryGate: _masteryGate,
        onSafeRun: _logSafeRun,
      );

  /// T-20261215-04 批 3：卡片 / 画像 / 教师建议持久化协作者。
  late final DiagnosisCardPersistence _cardPersistence =
      DiagnosisCardPersistence(
        sessionRepo: _sessionRepo,
        teacherSuggestionRepo: _teacherSuggestionRepo,
        studentModelRepo: _studentModelRepo,
        onSafeRun: _logSafeRun,
      );

  /// T-20261223-01：入口观察异步尾任务协作者（完成后回填摘要卡剧情层）。
  late final DiagnosisEntryObservationBackfill _entryObservationBackfill =
      DiagnosisEntryObservationBackfill(
        sessionRepo: _sessionRepo,
        diagnosisRepo: _diagnosisRepo,
        observationRepo: _editorObservationRepo,
        referenceRepo: _referenceRepo,
        chapterRepo: _chapterRepo,
        outlineRepo: _outlineRepo,
        llmClient: _llmClient,
        onApplied: _onSummaryApplied,
      );

  /// 最近一轮诊断挂起的入口观察尾任务（测试 / 取证读取；await 后回填落定）。
  @visibleForTesting
  Future<void>? pendingEntryObservation;

  /// 等当前挂起的入口观察尾任务收尾；没有在途尾任务时直接返回。
  ///
  /// 范围跑批串行用：尾任务持全局闸门跑入口观察，若不等它收尾就进下一章，
  /// 下一章分块请求会撞闸门抛 [LlmInFlightException]。chat 单章链路不受影响。
  Future<void> drainPendingTail() async {
    final tail = pendingEntryObservation;
    if (tail != null) await tail;
  }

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
    void Function(String messageId, String sessionId)? onSummaryApplied,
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
       _onFactBatch = onFactBatch,
       _onSummaryApplied = onSummaryApplied;

  /// SafeRun 降级统一留痕（CR-51）：失败路径不阻断主流程，debugPrint + captureError 落
  /// error_logs。[unsavedFor] 非空 = 「诊断结果本轮未落库」族，同步登记内存态缺口表；其余 18 处无关降级不传此参，不会误报。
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

    /// 回执 §28.5：二次校验（schema）不通过时的首个出错字段名（由 tracker 合成拒因）。
    /// parser 已拒时优先用 parser 的拒因（更具体）；两者皆无才算「归不了类」。
    String? schemaErrorField,
  }) async {
    _recordBlockEmittedSignal(diagnosis, inDiagnosisBlock: attempted);
    await _failureTracker.record(
      sessionId: sessionId,
      attempted: attempted,
      success: diagnosis != null,
      rejectReason: rawParse.rejectReason,
      schemaErrorField: schemaErrorField,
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
    DiscoverySectionCard? discovery, // S3：null = 未走到发现层 ⇒ 卡片不落 key ⇒ S0
    ChunkDiagnosisBreakdown? chunkBreakdown,
    String? targetRefType,
    String? targetRefId,
    bool deferEntryObservation = false,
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
    final messageId = await _persistAndWriteMessage(
      sessionId: sessionId,
      fullContent: fullContent,
      displayContent: parsed.displayContent,
    );
    await _emitDiagnosisDownstream(
      sessionId: sessionId,
      messageId: messageId,
      fullContent: fullContent,
      diagnosis: parsed.diagnosis,
      source: diagnosisSourceFromInjection(chapterContent: chapterContent),
      discovery: discovery,
      chunkBreakdown: chunkBreakdown,
      targetRefType: targetRefType,
      targetRefId: targetRefId,
      deferEntryObservation: deferEntryObservation,
    );
    // V3 埋点（ADR-0005）：长文链路同样出块 ⇒ 分母必须含此路径（否则质疑率虚高）；A2：出块埋点与成败记录同处收口，原因随之落日志。本路径 attempted 恒 true。
    await _recordOutcomeFromParse(
      sessionId,
      rawParse: rawParse,
      diagnosis: parsed.diagnosis,
      attempted: true,
      failureContent: fullContent,
      schemaErrorField: parsed.schemaErrorField,
    );
    return messageId;
  }

  /// 落大纲 / 剥协议块 → 写助手消息 → 通知事实批次，返回消息 id。
  Future<String> _persistAndWriteMessage({
    required String sessionId,
    required String fullContent,
    required String displayContent,
  }) async {
    final persisted = await _persistOutlineAndStrip(
      sessionId: sessionId,
      fullContent: fullContent,
      displayContent: displayContent,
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
    required DiagnosisSource? source,
    required DiscoverySectionCard? discovery,
    ChunkDiagnosisBreakdown? chunkBreakdown,
    String? targetRefType,
    String? targetRefId,
    bool deferEntryObservation = false,
  }) async {
    // C103：长文链路补齐 GenUI 卡片（短链路在 commit 前插入，卡片顺序一致）。
    await _insertGenuiCardFromContent(sessionId, fullContent);
    if (diagnosis == null) return;
    // 顺序保持在 commit 之前：commit 若抛错，探针记录已经落下。
    // 锚定结果只依赖诊断对象与原文，与落库成败无关（commit 失败也不该一起丢观测数据）。
    await _probeAnchors(sessionId, diagnosis, source);
    await _commitDiagnosisWithTeacher(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      source: source,
      discovery: discovery,
      chunkBreakdown: chunkBreakdown,
      targetRefType: targetRefType,
      targetRefId: targetRefId,
      deferEntryObservation: deferEntryObservation,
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
    DiagnosisSource? source,
  ) async {
    try {
      final evidence = <String, List<String>>{};
      for (final s in diagnosis.syndromes) {
        // 同一症候 ID 出现两次时不覆盖（覆盖会让分母少算），改为合并。
        (evidence[s.syndromeId] ??= <String>[]).addAll(s.evidence);
      }
      final report = probeAnchors(
        sourceText: source?.text,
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
    required DiagnosisSource? source,
    required DiscoverySectionCard? discovery,
    ChunkDiagnosisBreakdown? chunkBreakdown,
    String? targetRefType,
    String? targetRefId,
    bool deferEntryObservation = false,
  }) async {
    // 显式引用优先（范围跑批传章节 ref）；没传才回落会话主引用（chat 单章老路径）。
    final ref = targetRefType != null && targetRefId != null
        ? (refType: targetRefType, refId: targetRefId)
        : await _resolvePrimaryRef(sessionId);
    await commitOrObserveCognitive(diagnosis, sessionId, messageId, () async {
      await _runDiagnosisCommitSequence(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        refType: ref.refType,
        refId: ref.refId,
        discovery: discovery,
        materialText: source?.text,
        quoteBasis: source?.quoteBasis,
        chunkBreakdown: chunkBreakdown,
        deferEntryObservation: deferEntryObservation,
      );
    });
    if (source != null) {
      await _triggerTeacherForLongPath(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        chapterContent: source.text,
      );
    }
    // 批量路径：教师流落库后再起步观察尾，避免观察尾抢全局闸门导致教师流快速失败。
    if (deferEntryObservation) {
      pendingEntryObservation = _startEntryObservationTail(
        sessionId: sessionId,
        messageId: messageId,
        materialText: source?.text,
        refType: ref.refType,
        refId: ref.refId,
      );
    }
  }

  /// C103：长文（批处理）链路 GenUI 卡片补齐（短链路在 commit 前插入同一卡片）。
  ///
  /// 原长文链路 [commitDiagnosisFromContent] 完全未解析/插入 GenUI 组件，导致
  /// 长文诊断不展示 GenUI 卡。复用短链路同一 [_cardPersistence.insertGenuiCardIfAny]。
  Future<void> _insertGenuiCardFromContent(
    String sessionId,
    String fullContent,
  ) async {
    await _cardPersistence.insertGenuiCardIfAny(
      sessionId,
      _genUi.parseGenuiBlock(fullContent),
    );
  }

  /// C103：长文（批处理）链路教师建议补齐（短链路经 [_triggerTeacherForDiagnosis]）。
  ///
  /// 长文为批处理提交、主回复流式已结束，故直调 [callTeacherStream] 并传
  /// no-op onStream（不触发流式 UI）。仅在 [teacherGatePasses]
  /// 命中时触发，结果经 [_cardPersistence.persistTeacherSuggestionIfAny] 落库为建议卡。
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
    if (!teacherGatePasses(diagnosis)) return;
    final teacherStream = await callTeacherStream(
      _llmClient,
      TeacherDiagnosisInput(
        diagnosis: diagnosis,
        chapterContent: chapterContent,
      ),
      (_) {},
    );
    if (teacherStream.teacher != null) {
      await _cardPersistence.persistTeacherSuggestionIfAny(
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
  ///
  /// 函数体复用 `diagnosis_block_schema_validate.dart`（R-019：与短链路**同一实现**，
  /// 此前两份拷贝、只差 attitude 透传）。[schemaErrorField] 让长文链路的 schema 失败
  /// 也带字段级归因，不再落 `unknown`。
  Future<
    ({
      String displayContent,
      ParsedDiagnosis? diagnosis,
      String? schemaErrorField,
    })
  >
  _parseDiagnosisFromContent({
    required String fullContent,
    required ParseResult rawParse,
  }) async {
    // ADR-C63：仅在有异常时输出，正常路径不增加噪声
    final dropLog = diagnosisDropLog(rawParse);
    if (dropLog.isNotEmpty) {
      debugPrint('[ChatService] commitDiagnosisFromContent 解析诊断$dropLog');
    }
    return validateDiagnosisBlock(
      fullContent: fullContent,
      rawParse: rawParse,
      displayContent: rawParse.displayContent,
      diagnosis: rawParse.diagnosis,
      attitude: null,
      diagnosisCapability: _diagnosis,
      onJsonDecodeFailed: _logSafeRun,
    );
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
    // 批次74/A6/ADR-C105 A1/T-20261208-03 的五步剥离序
    // （OUTLINE→FACT→GENUI→TRAINING→DIAGNOSIS）
    // T-20261220-04 B2：与 `_stripProtocolBlocks` 归一为同一实现，此链不再自带副本。
    final cleaned = stripAllProtocolBlocks(displayContent);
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

  /// T-20261224-18：截断 / 传输层不完整返回登记（计数 + 留痕 + 失败卡），委托跟踪器。
  Future<void> recordTransportFailure({
    required String sessionId,
    required String reason,
    String? failureContent,
    void Function(String reason)? onMarkLastUserFailed,
  }) => _failureTracker.recordTransportFailure(
    sessionId: sessionId,
    reason: reason,
    failureContent: failureContent,
    onInsertFailed: _logSafeRun,
    onMarkLastUserFailed: onMarkLastUserFailed,
  );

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
    QuoteBasis? quoteBasis,
    ChunkDiagnosisBreakdown? chunkBreakdown,
    bool deferEntryObservation = false,
  }) async {
    try {
      await _commitHistoryAndFingerprint(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        refType: refType,
        refId: refId,
        isTeachingRound: isTeachingRound,
        materialText: materialText,
        quoteBasis: quoteBasis,
      );
      // T-20261223-01：入口观察为异步尾任务，落库后即推进摘要卡/迁移；批量路径可后置
      // （deferEntryObservation），避免观察尾抢全局闸门导致教师流快速失败、建议卡丢失。
      if (!deferEntryObservation) {
        pendingEntryObservation = _startEntryObservationTail(
          sessionId: sessionId,
          messageId: messageId,
          materialText: materialText,
          refType: refType,
          refId: refId,
        );
      }
      await _finalizeCommitted(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        advice: advice,
        discovery: discovery,
        materialText: materialText,
        chunkBreakdown: chunkBreakdown,
      );
    } catch (e, s) {
      _logSafeRun('诊断写入', e, s, messageId);
    }
  }

  /// 落库成功后的收尾：安静重置子阶段 → 摘要卡 / 阶段迁移 / 风格画像。
  Future<void> _finalizeCommitted({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    String? advice,
    DiscoverySectionCard? discovery,
    String? materialText,
    ChunkDiagnosisBreakdown? chunkBreakdown,
  }) async {
    await _resetSubphaseQuietly(sessionId);
    await _afterDiagnosisCommitted(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      advice: advice,
      discovery: discovery,
      materialText: materialText,
      chunkBreakdown: chunkBreakdown,
    );
  }

  /// 写诊断历史并回读指纹组；与观察尾 / 收尾段解耦。
  Future<void> _commitHistoryAndFingerprint({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? refType,
    required String? refId,
    required bool isTeachingRound,
    required String? materialText,
    required QuoteBasis? quoteBasis,
  }) async {
    await _diagnosisService.commitDiagnosisWithHistory(
      await _buildDiagnosisInput(
        sessionId: sessionId,
        messageId: messageId,
        diagnosis: diagnosis,
        refType: refType,
        refId: refId,
        isTeachingRound: isTeachingRound,
        chapterText: materialText,
        quoteBasis: quoteBasis,
      ),
    );
    await _reportFingerprintGroup(sessionId);
  }

  /// 起步入口观察尾任务（批量后置路径在教师流落库后显式调用）。
  Future<void> _startEntryObservationTail({
    required String sessionId,
    required String messageId,
    String? materialText,
    String? refType,
    String? refId,
  }) => _entryObservationBackfill.run(
    sessionId: sessionId,
    diagnosisMessageId: messageId,
    materialText: materialText,
    targetRefType: refType,
    targetRefId: refId,
  );

  /// 诊断成功后安静重置子阶段；失败只记日志、不阻断主链（原内联 try/catch 提取，事务语义不变）。
  Future<void> _resetSubphaseQuietly(String sessionId) async {
    try {
      await _stateRepo.updateSubphase(sessionId, null);
    } catch (e, s) {
      _logSafeRun('诊断后重置子阶段', e, s);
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
    ChunkDiagnosisBreakdown? chunkBreakdown,
  }) async {
    await _insertDiagnosisSummaryCard(
      sessionId: sessionId,
      diagnosis: diagnosis,
      messageId: messageId,
      advice: advice,
      discovery: discovery,
      chapterText: materialText,
      chunkBreakdown: chunkBreakdown,
    );
    await _diagnosisCommitter.applyPhaseMigration(
      sessionId: sessionId,
      diagnosis: diagnosis,
    );
    await _cardPersistence.persistStyleProfileIfAny(
      sessionId,
      diagnosis.styleProfile,
    );
    // 批十六（§4-513 续）：落库序列全成功后恰 1 次；只传结构化标识（症候 ID），不传稿件原文。
    // §4-516 续：text_len 恒发；text_fp 仅 ≥200 字符且算得出时发（缺键 = 不可判）；失败不阻断。
    InteractionEventService.recordDiagnosed(
      sessionId,
      diagnosis.syndromes.map((s) => s.syndromeId).toList(),
      materialText: materialText,
    );
  }

  /// 私有 helper：构造诊断落库输入（两条路径共用，消除超长参数列表）。
  /// G10（2026-12-12）：归因键的 model / temperature 现从配置与 app_state 读实值；
  /// 构造体自本文件搬到 `diagnosisInputForCommit`（真分解，行为零变更）。
  Future<DiagnosisInput> _buildDiagnosisInput({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? refType,
    required String? refId,
    bool isTeachingRound = false,
    String? chapterText,
    QuoteBasis? quoteBasis,
  }) async => diagnosisInputForCommit(
    sessionId: sessionId,
    messageId: messageId,
    diagnosis: diagnosis,
    refType: refType,
    refId: refId,
    isTeachingRound: isTeachingRound,
    chapterText: chapterText,
    quoteBasis: quoteBasis,
    modelId: await _attributionKeyReader.modelId(),
    temperatureTier: await _attributionKeyReader.temperatureTier(),
  );

  /// v52（同指纹归组）：落库后读一次归组读数，只打日志；不产生新结论、不写库、不阻断主链（仓储没装配 / 读失败只记一行）。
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
    String? chapterContent,
    required SendMessageOptions options,
  }) async {
    final session = await _sessionRepo.getSession(sessionId);
    final boundToBook =
        (session?.manuscriptId?.trim().isNotEmpty ?? false) ||
        (session?.chapterId?.trim().isNotEmpty ?? false);
    if (boundToBook) {
      // AC-6（T-20261218-07）：来源闸留痕，纯读数；OR 语义与放行结果不变。
      debugPrint('[SourceGate] pass=binding');
      return true;
    }

    final refs = await _referenceRepo.listReferences(sessionId);
    if (refs.isNotEmpty) {
      debugPrint('[SourceGate] pass=reference');
      return true;
    }

    // T-20261219-05：材料面取值走值对象；OR 语义不变。
    final material = diagnosisSourceFromInjection(
      chapterContent: chapterContent,
      chapterFullText: options.chapterFullText,
    );
    if (material != null || primaryRef != null) {
      debugPrint('[SourceGate] pass=material');
      return true;
    }
    debugPrint('[SourceGate] block=none');
    return false;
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
    // ADR-C105 A1/N6：协议层三项聚合一处 · B1/A2：成败记录与解析侧原因同处落地。
    final protocol = _resolveProtocolLayer(fullContent, displayContent);
    displayContent = protocol.displayContent;
    await _recordOutcomeFromParse(
      sessionId,
      rawParse: rawParse,
      diagnosis: diagnosis,
      attempted: inDiagnosisBlock,
      failureContent: fullContent,
      schemaErrorField: validated.schemaErrorField,
    );

    return (
      displayContent: displayContent,
      diagnosis: diagnosis,
      genuiComponents: protocol.genuiComponents,
      factCount: factOutcome.count,
      factManuscriptId: factOutcome.manuscriptId,
      trainingResult: protocol.trainingResult,
      hadTrainingProtocolBlock: protocol.hadTrainingProtocolBlock,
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
  /// - `genuiComponents` / `trainingResult` 解析源 = 原始回复 `fullContent`（未剥离）
  ({
    String displayContent,
    List<GenUiComponent>? genuiComponents,
    TrainingResult? trainingResult,
    bool hadTrainingProtocolBlock,
  })
  _resolveProtocolLayer(String fullContent, String displayContent) {
    return (
      displayContent: _stripProtocolBlocks(displayContent),
      genuiComponents: _genUi.parseGenuiBlock(fullContent),
      trainingResult: parseTrainingProtocol(fullContent)?.result,
      hadTrainingProtocolBlock: fullContent.contains('[YS_TRAINING]'),
    );
  }

  /// 协议块剥离（R-019 真分解：协议块剥离聚合为一处）。
  ///
  /// **T-20261220-04 B2 归一**：五步链真源移到
  /// `services/protocol_block_strip.dart` 的 [stripAllProtocolBlocks]，
  /// 本方法与长文链路 `_persistOutlineAndStrip` 同时改为委托它 ——
  /// 此前两份同构链靠"手工同步"，ADR-C105 A1 就是漏同步漏出原始 JSON 的。
  String _stripProtocolBlocks(String content) =>
      stripAllProtocolBlocks(content);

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
  ///
  /// 函数体已整体迁到 `diagnosis_block_schema_validate.dart`（R-019 真分解：本文件
  /// 是 1665 行存量超限文件、变胖容差 0）。此处只做依赖注入，**无逻辑**。
  ({
    String displayContent,
    ParsedDiagnosis? diagnosis,
    String? schemaErrorField,
  })
  _validateDiagnosisBlock({
    required String fullContent,
    required ParseResult rawParse,
    required String displayContent,
    required ParsedDiagnosis? diagnosis,
    required AttitudeLevel attitude,
  }) => validateDiagnosisBlock(
    fullContent: fullContent,
    rawParse: rawParse,
    displayContent: displayContent,
    diagnosis: diagnosis,
    attitude: attitude,
    diagnosisCapability: _diagnosis,
    onJsonDecodeFailed: _logSafeRun,
  );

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
    if (teacherGatePasses(diagnosis) &&
        !diagnosisOnly &&
        (!inDirectExplain || bypassDirectExplain(diagnosis))) {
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

  /// 关4（T-20261224-19）：坏帧 ⇒ `sse_bad_json`；真·零内容 ⇒ `empty_stream`。
  void _emitEmptyContentError(SendMessageCallbacks callbacks) {
    final bad = _llmClient.lastSseBadFrames;
    debugPrint(
      '[ChatService] 步骤10: combinedContent 为空，触发 onError'
      '（坏帧=${bad.count}，首帧摘要=${bad.sample}）',
    );
    final reason = bad.hadBadFrames
        ? kDiagnosisFailureSseBadJson
        : kDiagnosisFailureEmptyStream;
    callbacks.emitError(bad.hadBadFrames ? 'AI 返回内容无法解析' : 'AI 返回为空', reason);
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
      hadBadFrames: _llmClient.lastSseBadFrames.hadBadFrames,
    );
    if (resolved.aborted) {
      _emitEmptyContentError(callbacks);
      return _abortedResult(parsed, teacher.teacher);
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
      hadTrainingProtocolBlock: parsed.hadTrainingProtocolBlock,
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
    required bool hadBadFrames,
  }) async {
    // S4b：判真同时记下保存物计数，供占位文案分型（诊断块优先于大纲实体）
    final validity = await _resolveEmptyContentValidity(
      combinedContent: combinedContent,
      diagnosis: diagnosis,
      primaryRef: primaryRef,
    );
    if (validity.isEmptyContent &&
        shouldAbortEmptyContent(validity.treatAsValid, hadBadFrames)) {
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
    // S4b：占位文案显式含「已保存」声明（诊断落库或大纲实体已持久化均属事实），防 ReplyReceiptGuard 误降级。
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

  /// 空响应判真判定（R-019 拆出）：combinedContent 为空时按既有判据判定 treatAsValid，
  /// 并带回保存物计数（诊断块 → 症候数；仅大纲实体 → 实体数）；非空正文直接返回 isEmptyContent=false，零行为变更。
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
  ParseAndPersistResult _abortedResult(
    _ParsedOutput parsed,
    TeacherResult? teacherResult,
  ) {
    return (
      aborted: true,
      displayContent: parsed.displayContent,
      diagnosis: parsed.diagnosis,
      teacherResult: teacherResult,
      messageId: '',
      finalContent: '',
      genuiComponents: parsed.genuiComponents,
      trainingResult: parsed.trainingResult,
      hadTrainingProtocolBlock: parsed.hadTrainingProtocolBlock,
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
    QuoteBasis? quoteBasis,
  }) async {
    // B-1：GenUI 卡片插入
    await _cardPersistence.insertGenuiCardIfAny(sessionId, genuiComponents);

    // 11：诊断提交 + 阶段迁移 + 诊断结果卡 + 风格画像
    if (diagnosis != null) {
      await commitOrObserveCognitive(diagnosis, sessionId, messageId, () async {
        // C126：teacherResult != null（Teacher 二次流）⇒ status='pending'（全量，不做 NO_OP），否则 confirmed。
        await _runDiagnosisCommitSequence(
          sessionId: sessionId,
          diagnosis: diagnosis,
          messageId: messageId,
          refType: primaryRef?.refType,
          refId: primaryRef?.refId,
          isTeachingRound: teacherResult != null,
          materialText: materialText,
          quoteBasis: quoteBasis,
          advice: _cardPersistence.teacherAdviceText(teacherResult),
        );
      });
    }

    // Teacher suggestion 写入（两路径复用）
    if (teacherResult != null) {
      await _cardPersistence.persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: teacherResult,
        messageId: messageId,
        diagnosis: diagnosis,
        rapidFire: rapidFire,
        flowBypassed: flowBypassed,
      );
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
    List<String>? otherChaptersText,
  }) async {
    return SummaryObservationReader(
      observationRepo: _editorObservationRepo,
      diagnosisRepo: _diagnosisRepo,
    ).readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
      chapterText: chapterText,
      outlineText: outlineMaterial,
      otherChaptersText: otherChaptersText,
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
    ChunkDiagnosisBreakdown? chunkBreakdown,
  }) async {
    try {
      final (:marks, :snapshot) = await _cardInputs(
        sessionId: sessionId,
        messageId: messageId,
        chapterText: chapterText,
      );
      final removedIds = await _diagnosisRepo.removedSyndromeIds(sessionId);
      final diagEff = dropRemovedSyndromes(diagnosis, removedIds);
      final reviewed = await resolveCards(
        messageId,
        diagEff,
        chapterText,
        markedBySyndromeId: marks.marked,
      );
      final cross = await _diagnosisRepo.crossChapterPairOf(marks.manuscriptId);
      final payload = _summaryPayloadBuilder.build(
        diagnosisId: messageId,
        diagnosis: diagEff,
        snapshot: snapshot,
        chapterTitle: await _resolveChapterTitle(sessionId),
        reviewed: reviewed,
        advice: advice,
        discovery: discovery,
        chapterText: chapterText,
        chunkBreakdown: chunkBreakdown,
        observationPending: true,
        crossChapter: cross.symptoms,
        crossChapterCharacters: cross.chars,
      );
      await insertDiagnosisSummaryCard(_sessionRepo, sessionId, payload);
    } catch (e, s) {
      _logSafeRun('诊断摘要卡插入失败不阻断主流程', e, s, messageId);
    }
  }

  /// 出卡前置读：轮次标记（章绑定 / 别章全文 / 已标症候）+ 观察快照。
  /// 抽出来只为压 R-019 函数行数；两步读的语义与顺序不变。
  Future<({RoundMarks marks, SummaryObservationSnapshot snapshot})>
  _cardInputs({
    required String sessionId,
    required String messageId,
    String? chapterText,
  }) async {
    final marks = await readRoundMarks(
      sessionRepo: _sessionRepo,
      chapterRepo: _chapterRepo,
      referenceRepo: _referenceRepo,
      diagnosisRepo: _diagnosisRepo,
      sessionId: sessionId,
    );
    final snapshot = await _summaryObservationSnapshot(
      sessionId: sessionId,
      messageId: messageId,
      chapterText: chapterText,
      outlineMaterial: await _outlineMaterialReader.read(sessionId),
      otherChaptersText: marks.otherChaptersText,
    );
    return (marks: marks, snapshot: snapshot);
  }

  /// 解析会话所属章节标题；章节 ID 取自主引用 refType='chapter' 的 refId；失败 / 无章节 / 读库失败 ⇒ null（不阻断卡片插入，详情标题回退字面）。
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

  /// 步骤 11（FEEDBACK）：训练结果解析 + teaching_history 写入 +
  /// 训练后 FSM 重评估 + 达标卡插入 + training_results 持久化。
  ///
  /// 实现已抽到 `diagnosis_training_feedback.dart`（T-20261215-04 批 3 真分解，
  /// 逐字等价；G13 已知限制等完整文档见该文件同名方法）。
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

    /// 关6 排查：原始回复是否含 `[YS_TRAINING]` 块（只进丢弃日志摘要）。
    bool? hadTrainingProtocolBlock,
  }) => _trainingFeedback.handleTrainingResult(
    sessionId: sessionId,
    currentSubphase: currentSubphase,
    displayContent: displayContent,
    userContent: userContent,
    trainingSyndromeId: trainingSyndromeId,
    activeProblems: activeProblems,
    callbacks: callbacks,
    trainingResult: trainingResult,
    selfAssessment: selfAssessment,
    hadTrainingProtocolBlock: hadTrainingProtocolBlock,
  );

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
/// （ADR-C67：上屏口径不动落库原话；2026-12-14 第 14 处读点同链）。字段列表在这里只写一遍，新增 `ParsedDiagnosis`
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
