// MessageInjector — system 消息注入编排器（独立类）
// ADR-C74 批次 K-7 拆分重构产物。
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'syndrome_tracker.dart';
import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/shared_constants.dart' show FocusSwitch;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/contracts/material_capability.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/event_fact_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/setting_entry_repository.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart' show nowSec;
import 'package:writingcoach/data/repositories/volume_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show
        ActiveFocusContext,
        ActiveSyndromeView,
        ChapterBrief,
        FocusSource,
        ManuscriptDetail,
        ReferenceItem,
        ReferenceResolvers,
        VolumeDetail,
        buildCausalityBreakContext,
        buildConflictObservationsContext,
        buildDialogueTagContext,
        buildGrammarLexicalContext,
        buildReferencesContext,
        buildStructuredSyndromeContext,
        buildSubplotClosureContext,
        buildParticipatingSettingsContext,
        findKeywordExcerpt;
import 'package:writingcoach/services/story_structure_profile.dart';
import 'package:writingcoach/services/character_identity.dart';
// 批次 E1-b-2：设定层适配入口（对位 character_identity 的共享判据出口）。
import 'package:writingcoach/services/world_setting.dart';
// C78 批次2b：conflict_detector 的 import 已移除——本文件改走
// character_identity 的共享判据入口（detectConflictsForFacts / fillConflictExcerpts），
// 不再直接引用 detectCharacterConflicts，避免调用方自行组合导致判据分叉。
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/dialogue_tag_detector.dart';
import 'package:writingcoach/services/event_causality_detector.dart';
import 'package:writingcoach/services/focus_resolver.dart' as focus;
import 'package:writingcoach/services/grammar_lexical_detector.dart';
import 'package:writingcoach/services/intent_classifier.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show PhaseSummaryCardPayload, SyndromeChangeItem, insertPhaseSummaryCard;
import 'package:writingcoach/services/outline_service.dart';
import 'package:writingcoach/services/premise_trigger.dart'
    show maybeInjectPremiseTeaching;
import 'package:writingcoach/services/style_fingerprint.dart';
import 'package:writingcoach/services/style_technique_router.dart';
import 'package:writingcoach/services/student_profile.dart';
import 'package:writingcoach/services/student_profile_format.dart';
import 'package:writingcoach/services/subplot_closure_detector.dart';
import 'package:writingcoach/services/spaced_repetition.dart';
import 'package:writingcoach/services/syndrome_skill_levels.dart';
import 'package:writingcoach/services/teaching_arbiter.dart';
import 'package:writingcoach/services/training_evaluator.dart';
import 'package:writingcoach/services/training_few_shot_library.dart';
import 'package:writingcoach/services/training_input_builder.dart';
import 'package:writingcoach/services/training_knowledge_base.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 系统消息注入编排器
///
/// sendMessage 主流程中 5 个 system 消息注入步骤（5.0 学员画像 / 5.1 引用 /
/// 5.1.x 章节观察 / 5.2 附属文件 / 6 诊断锁）的独立持有者。
/// 通过 markStage 闭包参数与 chat_service 主链解耦，
/// 维持 sendMessage 主流程的整体节拍不变。
class MessageInjector {
  // ─── 必备依赖（聚类 A 共性，见 RECON §4）───
  final SessionRepository _sessionRepo;
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;
  final ReferenceCapability _referenceRepo;
  final ChapterRepository _chapterRepo;
  final ManuscriptRepository _manuscriptRepo;
  final VolumeRepository? _volumeRepo;
  final MasteryGate _masteryGate;

  /// 协议块字符串构造（K-3 已迁 DiagnosisCommitter），通过 DI 复用
  final DiagnosisCommitter _diagnosisCommitter;

  /// 附属文件格式化（5.2 注入）
  final MaterialCapability _material;

  // ─── 可选依赖（X-041c 模式：nullable，不装配则跳过对应观察项）───
  final CharacterFactRepository? _characterFactRepo;
  final EventFactRepository? _eventFactRepo;
  final SubplotFactRepository? _subplotFactRepo;
  final OutlineRepository? _outlineRepo;
  final WorldFactRepository? _worldFactRepo;
  final SettingEntryRepository? _settingEntryRepo;

  // ─── 内部状态：4 个缓存，跟着方法一起搬 ───
  /// 引用详情预载缓存（每次 injectReferences 调用前预加载，调用后清空）
  /// A-3 N+1 消除的产物：单次 `WHERE id IN(...)` 批量取全，
  /// 因 buildReferencesContext 是同步函数需要同步缓存访问
  final Map<String, AttachedFileRow> _cachedAttachedFiles = {};
  final Map<String, ChapterBrief> _cachedChapters = {};
  final Map<String, ManuscriptDetail> _cachedManuscripts = {};

  /// 卷引用缓存（方案2b：卷结构信息注入）
  final Map<String, VolumeDetail> _cachedVolumes = {};

  /// 批次63（B62b）：L1 意图向量——每个 session 最近 3 次交互意图
  /// 随 _injectProfileAndIntents 迁入
  final Map<String, List<String>> _recentIntentsBySession = {};

  /// A-1c：认知风格注文（无 onboarding 时随画像计算，历史之后追加）。
  /// 依赖当前会话消息关键词计数，属消息级动态项，不得留在稳定注入段。
  String? _cognitiveStyleNote;

  /// 懒加载大纲服务缓存
  ///（与 ChatService._ensureOutlineService / DiagnosisCommitter._ensureOutlineService 同语义）
  OutlineService? _outlineService;

  MessageInjector({
    required SessionRepository sessionRepo,
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    required ManuscriptRepository manuscriptRepo,
    VolumeRepository? volumeRepo,
    required DiagnosisCommitter diagnosisCommitter,
    required MaterialCapability material,
    CharacterFactRepository? characterFactRepo,
    EventFactRepository? eventFactRepo,
    SubplotFactRepository? subplotFactRepo,
    OutlineRepository? outlineRepo,
    WorldFactRepository? worldFactRepo,
    SettingEntryRepository? settingEntryRepo,
    TrainingResultRepository? trainingResultRepo,
  }) : _sessionRepo = sessionRepo,
       _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo,
       _referenceRepo = referenceRepo,
       _chapterRepo = chapterRepo,
       _manuscriptRepo = manuscriptRepo,
       _volumeRepo = volumeRepo,
       _diagnosisCommitter = diagnosisCommitter,
       _material = material,
       _characterFactRepo = characterFactRepo,
       _eventFactRepo = eventFactRepo,
       _subplotFactRepo = subplotFactRepo,
       _outlineRepo = outlineRepo,
       _worldFactRepo = worldFactRepo,
       _settingEntryRepo = settingEntryRepo,
       _masteryGate = MasteryGate(trainingResultRepo);

  /// 懒加载大纲服务（批次7 O2 模式）
  OutlineService? _ensureOutlineService() {
    _outlineService ??= _outlineRepo != null
        ? OutlineService(_outlineRepo)
        : null;
    return _outlineService;
  }

  // ════════════════════════════════════════════════════════════════
  // 公开 API：5 个注入入口（每个 ≤ 50 行 R-019 硬上限）
  // ════════════════════════════════════════════════════════════════

  /// 5.0 学员画像 + 教学计划延续注入
  ///
  /// chat_service.dart 原 _injectProfileAndIntents L1112-L1184 = 73 行
  /// 按 R-019 已拆为 4 个 helper。
  ///
  /// ★ A-1（2026-09-15）：原第 3/4 项「意图向量 + 颗粒度」已迁出至
  /// [injectTrailingHints]（历史之后注入）。原因：这两项依赖**当前 user
  /// 消息内容**与会话滚动意图窗口，逐轮必变；在注入段中段会让其后所有
  /// 内容（含追加式历史、Live 约束）每轮全价 miss。真机实测：注入段第 3
  /// 项起错位 ⇒ 稳态每轮 miss 5.0–5.3k tokens。
  Future<void> injectProfileAndIntents({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _injectStudentProfile(
      sessionId: sessionId,
      messages: messages,
      markStage: markStage,
    );
    await _injectPreviousTeachingPlan(sessionId: sessionId, messages: messages);
  }

  /// 5.0.3 A-1：每轮必变的意图/颗粒度提示（**历史之后**注入）。
  ///
  /// 前缀稳定契约：prompt 前缀必须逐轮逐字节相同才能命中上下文缓存。
  /// 本方法产出的两类提示都依赖当前 user 消息：
  ///   - [_injectUserIntentVector]：`classifyUserIntent(content)` + 最近 3 次
  ///     意图滚动窗口 ⇒ 内容变 **或整项消失**（`compose` 返回 null）；
  ///   - [_injectReplyDetailGuidance]：`detectReplyDetail(content)` 命中
  ///     长话短说/详细点信号时才有内容。
  /// 二者置于历史之后 ⇒ 前面的注入段 + Live + 历史全部保持前缀稳定。
  void injectTrailingHints({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
  }) {
    _injectUserIntentVector(
      sessionId: sessionId,
      content: content,
      messages: messages,
    );
    _injectReplyDetailGuidance(content: content, messages: messages);
    // T-20261110-13：P031 前提层承接（甲裁定）——题材关键词命中轮注入
    // 教学上下文（非诊断触发，G1 诊断优先判据在 premise_trigger 内）。
    maybeInjectPremiseTeaching(content: content, messages: messages);
    // A-1c：认知风格注文（消息级动态项）追加在历史之后——前缀保持稳定。
    final note = _cognitiveStyleNote;
    if (note != null) {
      messages.add(ChatMessage(role: 'system', content: note));
    }
  }

  /// 5.1 引用内容注入（含 K-8 合并的 _preloadReferenceDetails）。
  ///
  /// 返回 primaryRef（5.2 附属文件注入推导 manuscriptId）+ chapterContent
  /// chat_service.dart 原 _injectReferences L1186-L1250 = 65 行 +
  /// 原 _preloadReferenceDetails L1641-L1725 = 85 行（K-8 合并），
  /// 按 R-019 拆为 6 个 helper。
  Future<({ReferenceItem? primaryRef, String? chapterContent})>
  injectReferences({
    required String sessionId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    final refs = await _loadReferencedItems(sessionId);
    if (refs.isEmpty) return (primaryRef: null, chapterContent: null);

    final referenceItems = refs.map(_toReferenceItem).toList();
    final primaryRef = _pickPrimaryRef(referenceItems);

    await _preloadReferenceDetails(refs: refs);
    final referencesContext = buildReferencesContext(
      referenceItems,
      resolvers: _buildReferenceResolvers(),
    );
    if (referencesContext.isNotEmpty) {
      markStage(BudgetStageNames.references);
      messages.add(ChatMessage(role: 'system', content: referencesContext));
    }
    _clearReferenceCaches();
    return (primaryRef: primaryRef, chapterContent: null);
  }

  /// 5.1.8 / 5.1.9 / 5.2：大纲实体 + 事实协议 + 附属文件注入
  ///
  /// chat_service.dart 原 _injectOutlineFactsAndFiles L1252-L1340 = 89 行，
  /// 按 R-019 拆为 3 个 helper。
  Future<void> injectOutlineFactsAndFiles({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (await _injectEntityMemory(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
    )) {
      await _injectEntityIndex(primaryRef: primaryRef, messages: messages);
    }
    await _injectFactProtocol(primaryRef: primaryRef, messages: messages);
    await _injectAttachedFiles(
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 5.1.2 - 5.1.7：章节诊断观察项注入
  ///
  /// chat_service.dart 原 _injectChapterObservations L1344-L1579 = 236 行，
  /// 按 R-019 拆为 7 个 helper（每个观察项独立可降级注入）。
  /// S1（R2）：新增必需参数 [markStage]——7 个观察段在**确认要注入时**
  /// 标记进预算闸门 [BudgetStageNames.ruleDetectors]（先标记后 add，
  /// ctx 为 null 不标记，防产生指向后续消息的脏索引——架构风险 1 纪律）。
  Future<void> injectChapterObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    // ADR-C106 A7：近轮热度所需的历史 user 文本（生产侧从 loaded.history
    // 下传，已排除本轮 content 防 double-count）。默认 const [] = 仅本轮进热度。
    List<String> priorUserTexts = const [],
  }) async {
    await _injectFactTableObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
      priorUserTexts: priorUserTexts,
    );
    await _injectTextObservations(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// R-019 编排 helper：事实表驱动观察（声线漂移 / F05 / 设定层 / F07 / F11）。
  Future<void> _injectFactTableObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    await _injectCoreFactObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    // R-019 拆分（2026-09-17）：设定类观察独立成方法防超 50 行。
    await _injectSettingObservations(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
      priorUserTexts: priorUserTexts,
    );
  }

  /// 事实表核心五类观察：声线漂移 / 冲突 / 世界观设定 / 因果 / 支线收束。
  ///
  /// 五者参数口径一致、顺序串行注入（R-019 从 _injectFactTableObservations 拆出）。
  Future<void> _injectCoreFactObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _injectVoiceDriftObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectConflictObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectWorldSettingObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectCausalityObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectSubplotClosureObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectStoryStructureProfile(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// ADR-0006：故事结构画像注入（事件序列 → 结构指标压缩块）。
  ///
  /// 与 F07 因果观察同款通道（运行时 system 消息、诊断轮守卫、chapter 引用
  /// 守卫、repo 非空守卫、异常不阻断），差异只在内容源：F07 只报「断裂」
  /// 清单，本块给「整体结构画像」（类型分布/因果覆盖/密度曲线/孤儿计数），
  /// 首行强制覆盖度声明（H-1）——事件是诊断派生的，不标注覆盖度就会
  /// 「局部冒充整体」。
  ///
  /// 覆盖度分子 = 本书 diagnosis_results 中 targetRefType=chapter 的
  /// targetRefId 去重集合（真实已诊断章节，非估计）；分母 = 非归档章节数。
  Future<void> _injectStoryStructureProfile({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_eventFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final events = await _eventFactRepo.listEvents(chapter.manuscriptId);
      if (events.isEmpty) return;
      final chapters = await _chapterRepo.listChapters(chapter.manuscriptId);
      if (chapters.isEmpty) return;
      final diagnosedKeys = await _collectDiagnosedChapterKeys(
        chapter.manuscriptId,
      );
      final profile = buildStoryStructureProfile(
        events: events
            .map(
              (e) => (
                name: e.name,
                chapter: e.chapter,
                chapterSortOrder: e.chapterSortOrder,
                eventType: e.eventType,
                causeEventId: e.causeEventId,
                stale: e.stale != 0,
              ),
            )
            .toList(),
        diagnosedChapterKeys: diagnosedKeys,
        totalChapters: chapters.length,
      );
      // H-2/降级路径：画像不可注入 ⇒ 不注入、不报错、不编造。
      if (!profile.injectable) return;
      markStage(BudgetStageNames.ruleDetectors);
      messages.add(ChatMessage(role: 'system', content: profile.text!));
    } catch (e, st) {
      _logSafeRun('结构画像注入失败不阻断主流程', e, st);
    }
  }

  /// 本书已诊断章节的身份键集合（chapter.sort_order 字符串化）。
  /// 诊断行 targetRefType=chapter 的 targetRefId 即 chapter id。
  Future<Set<String>> _collectDiagnosedChapterKeys(String manuscriptId) async {
    final rows = await _diagnosisRepo.listDiagnosesForManuscript(manuscriptId);
    final chapterIds = rows
        .where((r) => r.targetRefType == 'chapter' && r.targetRefId != null)
        .map((r) => r.targetRefId!)
        .toSet();
    if (chapterIds.isEmpty) return const {};
    final chapters = await _chapterRepo.getChaptersByIds(chapterIds.toList());
    return chapters.map((c) => c.sortOrder.toString()).toSet();
  }

  /// 设定类观察注入（第二批）：命中展开 →（无命中退化）钉选名片 +
  /// 自定义设定 + 负断言。
  Future<void> _injectSettingObservations({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    final hit = await _injectHitSettings(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    if (!hit) {
      // L2 退化层：先用户显式钉选，再近轮热度（都不退化为空上下文）。
      await _injectPinnedCards(
        content: content,
        primaryRef: primaryRef,
        messages: messages,
        markStage: markStage,
      );
      await _injectHotCards(
        content: content,
        primaryRef: primaryRef,
        messages: messages,
        markStage: markStage,
        priorUserTexts: priorUserTexts,
      );
    }
    await _injectParticipatingSettings(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectNegativeAssertions(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// R-019 编排 helper：本章正文驱动观察（基础文法 / 对话标签）。
  Future<void> _injectTextObservations({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _injectGrammarObservation(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectDialogueTagObservation(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// P2-9：症候复习调度注入（FSRS 间隔重复，P3 档）。
  ///
  /// 兑现 P3 prompt 承诺（skills_advanced_outline_p4.dart「P3 复习调度」）：
  /// 为每个活跃症候计算复习间隔，到期/临期者注入优先处理指引。
  /// 无活跃症候或全部 fresh → 不注入（P3 指引：无到期则继续当前循环）。
  Future<void> injectReviewSchedule({
    required String sessionId,
    required TeachingPhase phase,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (phase != TeachingPhase.p3Training) return;
    try {
      final active = await _diagnosisRepo.listActiveProblems(sessionId);
      if (active.isEmpty) return;
      final history = await _studentModelRepo.getTeachingHistory(sessionId);
      final now = nowSec();
      final scheduled = _classifyReviewSchedule(
        active: active,
        history: history,
        now: now,
      );
      if (scheduled.due.isEmpty && scheduled.upcoming.isEmpty) return;
      markStage(BudgetStageNames.reviewSchedule);
      messages.add(
        ChatMessage(
          role: 'system',
          content: _buildReviewScheduleSection(scheduled),
        ),
      );
    } catch (_) {
      // R-028 边界：复习调度解析失败不阻断发送（降级为不注入）
    }
  }

  /// P2-9 helper：逐症候判定复习状态（R-019 拆出，<=50 行）。
  ({List<String> due, List<String> upcoming}) _classifyReviewSchedule({
    required List<ActiveProblemView> active,
    required List<Map<String, dynamic>> history,
    required int now,
  }) {
    final due = <String>[];
    final upcoming = <String>[];
    for (final p in active) {
      final recs = _syndromeTrainingRecords(history, p.syndromeId);
      if (recs.isEmpty) continue;
      // 批1·N2：有效通过次数（含用户回忆难度自评折算；无自评 = 原值，
      // 与改造前逐字节相同）。间隔与到期状态**共用同一个有效次数** ——
      // 否则会出现「间隔 8 天」与「已到期」并存的自相矛盾。
      final effectivePasses = _effectivePasses(recs);
      final lastTs = (recs.last['timestamp'] as num?)?.toInt() ?? now;
      final daysSince = ((now - lastTs) / 86400).floor();
      final label =
          '${p.syndromeId} ${p.syndromeName}（距上次训练 $daysSince 天，间隔 ${fsrsIntervalDaysFor(effectivePasses)} 天）';
      final status = reviewStatusFor(effectivePasses, daysSince);
      if (status == ReviewStatus.due) {
        due.add(label);
      } else if (status == ReviewStatus.upcoming) {
        upcoming.add(label);
      }
    }
    return (due: due, upcoming: upcoming);
  }

  /// P2-9 helper：过滤指定症候的训练记录（按时间 ASC）。
  ///
  /// ★ 单轨ID（2026-10-05）：直比`syndromeId`，不再过归一函数。
  List<Map<String, dynamic>> _syndromeTrainingRecords(
    List<Map<String, dynamic>> history,
    String syndromeId,
  ) {
    return history
        .where(
          (r) =>
              r['type'] == 'training' &&
              r['syndromeId'] is String &&
              r['syndromeId'] == syndromeId,
        )
        .toList()
      ..sort((a, b) {
        final ta = (a['timestamp'] as num?)?.toInt() ?? 0;
        final tb = (b['timestamp'] as num?)?.toInt() ?? 0;
        return ta.compareTo(tb);
      });
  }

  /// P2-9 helper：末尾连续通过次数（B2：按本地自然日去重）。
  ///
  /// 间隔阶梯（1/2/4/8/14 天）以「跨天回忆」为单位推进：同一自然日内的
  /// 多次 passed 只记 1 次步进，防止一天内连刷把阶梯一日拉满到 14 天。
  /// 遇到第一条非 passed 即断链（失败重置语义不变）。
  int _countTrailingPasses(List<Map<String, dynamic>> recs) {
    var passes = 0;
    int? lastDay;
    for (final r in recs.reversed) {
      if (r['result'] != 'passed') break;
      final ts = (r['timestamp'] as num?)?.toInt() ?? 0;
      final day = _localDayKey(ts);
      if (day == lastDay) continue; // 同一自然日的重复通过不累计步进
      lastDay = day;
      passes++;
    }
    return passes;
  }

  /// B2 helper：unix 秒 → 本地自然日键（yyyyMMdd），用于同日去重。
  int _localDayKey(int tsSec) {
    final d = DateTime.fromMillisecondsSinceEpoch(tsSec * 1000);
    return d.year * 10000 + d.month * 100 + d.day;
  }

  /// 批1·N2 helper：**有效**连续通过次数（含用户回忆难度自评折算）。
  ///
  /// - 无自评（旧数据 / 学员跳过 / 值无法解析）⇒ **原值返回**，与改造前逐字节相同
  /// - 有自评 ⇒ `effectivePassesFor` 折算（again 归零 / hard −1 / good 0 / easy +1）
  int _effectivePasses(List<Map<String, dynamic>> recs) {
    if (recs.isEmpty) return 0;
    final passes = _countTrailingPasses(recs);
    final rating = FsrsRating.fromValue(recs.last['userRating'] as String?);
    return rating == null ? passes : effectivePassesFor(passes, rating);
  }

  /// P2-9 helper：复习调度段文案。
  String _buildReviewScheduleSection(
    ({List<String> due, List<String> upcoming}) scheduled,
  ) {
    final sb = StringBuffer('### 症候复习调度（FSRS 间隔重复）\n\n');
    if (scheduled.due.isNotEmpty) {
      sb.writeln('**到期需复习（本轮优先，至多 2 个）**：');
      for (final l in scheduled.due.take(2)) {
        sb.writeln('- $l —— 学员可提取性低，容易遗忘，优先安排复习');
      }
    }
    if (scheduled.upcoming.isNotEmpty) {
      sb.writeln('**即将到期（可预防性巩固）**：');
      for (final l in scheduled.upcoming.take(3)) {
        sb.writeln('- $l');
      }
    }
    return sb.toString();
  }

  /// 返回 trainingSyndromeId（X-1-7-2 训练记录用）；原 chat_service L841-L1108 按 R-019 拆为 6 个 helper。
  Future<String?> injectDiagnosisLock({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required BeginnerLevel? beginnerLevel,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    String? trainingSyndromeId,
  }) async {
    // 显式 ID 先于空集早退；不在活跃集时只记账，不伪造上下文。
    if (trainingSyndromeId?.isNotEmpty == true &&
        !activeProblems.any((p) => p.syndromeId == trainingSyndromeId)) {
      return trainingSyndromeId;
    }
    if (activeProblems.isEmpty) return null;
    final focusResult = await _resolveTrainingFocus(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      beginnerLevel: beginnerLevel,
      trainingSyndromeId: trainingSyndromeId,
    );
    _injectFocusRejectionContext(
      messages: messages,
      rejectReason: focusResult.rejectReason,
    );
    await _evaluateActiveFocusProblem(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      focusResult: focusResult,
      messages: messages,
      markStage: markStage,
    );
    await _injectStructuredSyndromeContext(
      sessionId: sessionId,
      activeProblems: activeProblems,
      focusResult: focusResult,
      messages: messages,
      markStage: markStage,
    );
    _injectStudentSkillLevelGuidance(
      beginnerLevel: beginnerLevel,
      messages: messages,
    );
    return focusResult.activatedFocusId;
  }

  /// 6 续：active focus problem 不为空时跑 §6.3 (介入 + 训练评估)
  Future<void> _evaluateActiveFocusProblem({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required _FocusResolveResult focusResult,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    final syndromeId =
        focusResult.activatedFocusId ??
        _pickFocusProblem(activeProblems, null)?.syndromeId;
    if (syndromeId == null) return;
    final focusProblem = _pickFocusProblem(
      activeProblems,
      focusResult.activatedFocusId,
    );
    if (focusProblem == null) return;
    await _injectInterventionLevel(
      sessionId: sessionId,
      focusSyndromeId: syndromeId,
      focusProblem: focusProblem,
      messages: messages,
    );
    await _injectTrainingEvaluationContext(
      sessionId: sessionId,
      currentSubphase: currentSubphase,
      focusSyndromeId: syndromeId,
      focusProblem: focusProblem,
      messages: messages,
      markStage: markStage,
      // D3：复用 arbiter 已算好的 trainingInput（fallback 时为 null，
      // _injectTrainingFsmAndContext 会回退到原 buildTrainingInputForActiveSyndrome
      // 调用——守「字节级一致」边界）
      trainingInput: focusResult.trainingInput,
    );
  }
  // ════════════════════════════════════════════════════════════════
  // injectProfileAndIntents helpers (4)
  // ════════════════════════════════════════════════════════════════

  /// 5.0：学员画像注入（跨会话上下文）
  Future<void> _injectStudentProfile({
    required String sessionId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // A-1c：认知风格段随消息关键词计数变化（消息级动态项），
    // 从稳定注入段移除，改由 injectTrailingHints 在历史之后追加。
    _cognitiveStyleNote = null;
    try {
      final profileResult = await buildStudentContext(
        diagnosisRepo: _diagnosisRepo,
        studentModelRepo: _studentModelRepo,
        sessionRepo: _sessionRepo,
        sessionId: sessionId,
        includeCognitiveStyle: false,
      );
      _cognitiveStyleNote = buildCognitiveStyleNote(
        profileResult.profile,
        hasOnboarding: profileResult.hasOnboarding,
      );
      if (profileResult.text.isNotEmpty) {
        markStage(BudgetStageNames.studentProfile);
        messages.add(ChatMessage(role: 'system', content: profileResult.text));
      }
    } catch (e, st) {
      _logSafeRun('画像注入失败不阻断主流程', e, st);
    }
  }

  /// 5.0.0b：注入上一轮教学焦点的 focus_reason + nextFocus
  Future<void> _injectPreviousTeachingPlan({
    required String sessionId,
    required List<ChatMessage> messages,
  }) async {
    try {
      final latestDiag = await _diagnosisRepo.getLatestDiagnosis(sessionId);
      if (latestDiag == null) return;
      final parts = <String>[];
      if (latestDiag.focusReason != null &&
          latestDiag.focusReason!.isNotEmpty) {
        parts.add('**上一轮教学焦点理由**：${latestDiag.focusReason}');
      }
      if (latestDiag.nextFocus != null && latestDiag.nextFocus!.isNotEmpty) {
        parts.add('**上轮设定的下一步方向**：${latestDiag.nextFocus}');
      }
      if (parts.isEmpty) return;
      messages.add(
        ChatMessage(
          role: 'system',
          content:
              '# 上一轮教学计划延续（系统注入）\n\n'
              '${parts.join('\n\n')}\n\n'
              '请保持教学连贯性，延续上轮设定的方向。',
        ),
      );
    } catch (e, st) {
      _logSafeRun('教学计划延续注入失败不阻断主流程', e, st);
    }
  }

  /// 5.0.1：意图分类（最近 3 次向量）
  void _injectUserIntentVector({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
  }) {
    final intent = classifyUserIntent(content);
    final recentIntents = _recentIntentsBySession.putIfAbsent(
      sessionId,
      () => [],
    );
    recentIntents.add(intent.value);
    if (recentIntents.length > 3) recentIntents.removeAt(0);
    final intentNote = buildIntentInstruction(intent, recentIntents);
    if (intentNote != null) {
      messages.add(ChatMessage(role: 'system', content: intentNote));
    }
  }

  /// 5.0.2：颗粒度控制（长话短说/详细点时注入）
  void _injectReplyDetailGuidance({
    required String content,
    required List<ChatMessage> messages,
  }) {
    final detailNote = buildReplyDetailInstruction(detectReplyDetail(content));
    if (detailNote != null) {
      messages.add(ChatMessage(role: 'system', content: detailNote));
    }
  }

  // ════════════════════════════════════════════════════════════════
  // injectReferences helpers（K-8 合并 _preloadReferenceDetails）
  // ════════════════════════════════════════════════════════════════

  /// 5.1：加载会话引用原始记录
  Future<List<ReferencedItem>> _loadReferencedItems(String sessionId) async {
    try {
      final refs = await _referenceRepo.listReferences(sessionId);
      return refs;
    } catch (e, st) {
      _logSafeRun('引用列表加载失败不阻断主流程', e, st);
      return const [];
    }
  }

  /// ReferencedItem → ReferenceItem（chat_context_builder 入参类型）
  ReferenceItem _toReferenceItem(ReferencedItem r) {
    return ReferenceItem(
      refType: r.refType,
      refId: r.refId,
      title: r.title,
      isPrimary: r.isPrimary,
      manuscriptId: r.manuscriptId,
      excerptRange: r.excerptRange,
    );
  }

  /// 主引用选择（isPrimary == 1 优先，回退首条）
  ReferenceItem? _pickPrimaryRef(List<ReferenceItem> items) {
    if (items.isEmpty) return null;
    return items.firstWhere((r) => r.isPrimary == 1, orElse: () => items.first);
  }

  /// 同步访问预载缓存的 resolver 三角
  ReferenceResolvers _buildReferenceResolvers() {
    return ReferenceResolvers(
      fileResolver: (fileId) => _cachedAttachedFiles[fileId],
      chapterResolver: (chapterId) => _cachedChapters[chapterId],
      manuscriptResolver: (manuscriptId) => _cachedManuscripts[manuscriptId],
      volumeResolver: (volumeId) => _cachedVolumes[volumeId],
    );
  }

  void _clearReferenceCaches() {
    _cachedAttachedFiles.clear();
    _cachedChapters.clear();
    _cachedManuscripts.clear();
    _cachedVolumes.clear();
  }

  /// A-3 N+1 消除：单次 `WHERE id IN(...)` 批量取全
  /// 按 refType 分 3 类，每类独立 try/catch 保留「单类失败不阻断」语义
  ///
  /// chat_service.dart 原 _preloadReferenceDetails L1641-L1725 = 85 行
  /// 按 R-019 拆为 1 个分发器 + 3 个查询段 helper。
  Future<void> _preloadReferenceDetails({
    required List<ReferencedItem> refs,
  }) async {
    if (refs.isEmpty) return;
    final chapterIds = <String>[];
    final manuscriptIds = <String>[];
    final fileIds = <String>[];
    final volumeRefs = <ReferencedItem>[];
    for (final ref in refs) {
      switch (ref.refType) {
        case 'chapter':
          chapterIds.add(ref.refId);
        case 'manuscript':
          manuscriptIds.add(ref.refId);
        case 'file':
          fileIds.add(ref.refId);
        case 'volume':
          volumeRefs.add(ref);
      }
    }
    await _preloadChapters(chapterIds);
    await _preloadAttachedFiles(fileIds);
    await _preloadManuscripts(manuscriptIds);
    await _preloadVolumes(volumeRefs);
  }

  /// 章节引用：单次 `WHERE id IN(...)` 取全
  Future<void> _preloadChapters(List<String> chapterIds) async {
    if (chapterIds.isEmpty) return;
    try {
      final chapters = await _chapterRepo.getChaptersByIds(chapterIds);
      for (final ch in chapters) {
        _cachedChapters[ch.id] = ChapterBrief(
          id: ch.id,
          title: ch.title,
          wordCount: ch.wordCount,
          sortOrder: ch.sortOrder,
          content: ch.content,
        );
      }
    } catch (e, st) {
      _logSafeRun('章节批量加载失败不阻断整体', e, st);
    }
  }

  /// 素材文件引用：单次 `WHERE id IN(...)` 取全
  Future<void> _preloadAttachedFiles(List<String> fileIds) async {
    if (fileIds.isEmpty) return;
    try {
      final files = await _referenceRepo.getAttachedFilesByIds(fileIds);
      for (final f in files) {
        _cachedAttachedFiles[f.id] = f;
      }
    } catch (e, st) {
      _logSafeRun('素材批量加载失败不阻断整体', e, st);
    }
  }

  /// 作品引用：manuscripts + 其章节，2 查询替代 2N
  Future<void> _preloadManuscripts(List<String> manuscriptIds) async {
    if (manuscriptIds.isEmpty) return;
    try {
      final manuscripts = await _manuscriptRepo.getManuscriptsByIds(
        manuscriptIds,
      );
      final msById = {for (final m in manuscripts) m.id: m};
      final chapters = await _chapterRepo.listChaptersForManuscripts(
        manuscriptIds,
      );
      final chaptersByMs = <String, List<ChapterBrief>>{};
      for (final ch in chapters) {
        (chaptersByMs[ch.manuscriptId] ??= []).add(
          ChapterBrief(
            id: ch.id,
            title: ch.title,
            wordCount: ch.wordCount,
            sortOrder: ch.sortOrder,
            content: ch.content,
          ),
        );
      }
      for (final id in manuscriptIds) {
        final m = msById[id];
        if (m == null) continue; // 目标被删，跳过（等价原 if(m==null) continue）
        _cachedManuscripts[id] = ManuscriptDetail(
          genre: m.genre,
          description: m.description,
          chapters: chaptersByMs[id] ?? const [],
        );
      }
    } catch (e, st) {
      _logSafeRun('作品批量加载失败不阻断整体', e, st);
    }
  }

  /// 卷引用：按作品分组取卷 + 卷内章节（方案2b 结构信息，不注入正文）。
  Future<void> _preloadVolumes(List<ReferencedItem> volumeRefs) async {
    final volRepo = _volumeRepo;
    if (volumeRefs.isEmpty || volRepo == null) return;
    try {
      final msIds = volumeRefs
          .map((r) => r.manuscriptId)
          .whereType<String>()
          .toSet()
          .toList();
      final allVolumes = <Volume>[];
      for (final msId in msIds) {
        allVolumes.addAll(await volRepo.listVolumes(msId));
      }
      final chapters = await _chapterRepo.listChaptersForManuscripts(msIds);
      final manuscripts = await _manuscriptRepo.getManuscriptsByIds(msIds);
      final msTitleById = {for (final m in manuscripts) m.id: m.title};
      for (final ref in volumeRefs) {
        final vol = allVolumes.where((v) => v.id == ref.refId).firstOrNull;
        if (vol == null) continue; // 卷已删，跳过
        final volChapters = chapters
            .where((c) => c.volumeId == vol.id)
            .map(
              (c) => ChapterBrief(
                id: c.id,
                title: c.title,
                wordCount: c.wordCount,
                sortOrder: c.sortOrder,
                content: c.content,
              ),
            )
            .toList();
        _cachedVolumes[vol.id] = VolumeDetail(
          title: vol.title,
          manuscriptTitle: msTitleById[ref.manuscriptId] ?? '',
          chapters: volChapters,
        );
      }
    } catch (e, st) {
      _logSafeRun('卷批量加载失败不阻断整体', e, st);
    }
  }

  // ════════════════════════════════════════════════════════════════
  // injectOutlineFactsAndFiles helpers (3)
  // ════════════════════════════════════════════════════════════════

  /// 5.1.8：大纲实体协议头注入（无条件——AI 从首轮即知晓 [YS_ENTITY] 协议）。
  /// 返回是否走 §5.1.8 条件命中，后续 _injectEntityIndex 据此判定。
  Future<bool> _injectEntityMemory({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return false;
    if (primaryRef?.refType != 'chapter') return false;
    final outlineService = _ensureOutlineService();
    if (outlineService == null) return false;
    try {
      messages.add(
        ChatMessage(
          role: 'system',
          content: outlineService.buildEntityProtocolContext(),
        ),
      );
      return true;
    } catch (e, st) {
      _logSafeRun('大纲记忆注入失败不阻断主流程', e, st);
      return false;
    }
  }

  /// 5.1.8（接续）：实体索引上下文注入（有实体才注入）
  Future<void> _injectEntityIndex({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    final outlineService = _ensureOutlineService();
    if (outlineService == null) return;
    final chapterId = primaryRef?.refId;
    if (chapterId == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(chapterId);
      if (chapter == null) return;
      final ctx = await outlineService.buildEntityIndexContext(
        chapter.manuscriptId,
      );
      if (ctx != null) {
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('大纲实体索引注入失败不阻断主流程', e, st);
    }
  }

  /// 5.1.9：时序知识图谱事实提取协议注入
  ///
  /// 2026-09-16 设定资料库第一批：注入「拒绝记忆」清单（源头抑制——
  /// AI 不得再次提议学员已否决的 (实体,属性,值)）。
  Future<void> _injectFactProtocol({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    if (primaryRef?.refType != 'chapter') return;
    if (_characterFactRepo == null &&
        _eventFactRepo == null &&
        _subplotFactRepo == null) {
      return;
    }
    final rejected = await _collectRejectedFacts(primaryRef);
    messages.add(
      ChatMessage(
        role: 'system',
        content: _diagnosisCommitter.buildFactProtocolContext(rejected),
      ),
    );
  }

  /// 设定资料库第一批：聚合当前作品全部 rejected 断言为拒绝记忆清单。
  /// 从 character 表遍历（world 侧 AI 写入通道未接线，暂无 rejected 来源）。
  Future<List<RejectedFact>> _collectRejectedFacts(
    ReferenceItem? primaryRef,
  ) async {
    if (primaryRef?.refType != 'chapter') return const [];
    final repo = _characterFactRepo;
    if (repo == null) return const [];
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return const [];
      final out = <RejectedFact>[];
      for (final c in await repo.listCharacters(chapter.manuscriptId)) {
        for (final a in CharacterFactRepository.parseAssertions(c.assertions)) {
          if (a.status == 'rejected' &&
              a.attribute.isNotEmpty &&
              a.value.isNotEmpty) {
            out.add(
              RejectedFact(
                entity: c.name,
                attribute: a.attribute,
                value: a.value,
              ),
            );
          }
        }
      }
      return out;
    } catch (e, st) {
      _logSafeRun('拒绝记忆聚合失败不阻断主流程', e, st);
      return const [];
    }
  }

  /// 5.2：附属文件上下文注入（V3：AI 可读取书籍下所有文件）
  Future<void> _injectAttachedFiles({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    try {
      final manuscriptId = await _deriveManuscriptId(primaryRef);
      if (manuscriptId == null) return;
      final files = await _referenceRepo.listAttachedFiles(manuscriptId);
      if (files.isEmpty) return;
      final fileInfos = files
          .map(
            (f) => AttachedFileInfo(
              fileName: f.fileName,
              fileRole: f.fileRole,
              content: f.content,
            ),
          )
          .toList();
      final fileContext = _material.formatAttachedFiles(fileInfos);
      if (fileContext != null && fileContext.isNotEmpty) {
        markStage(BudgetStageNames.attachedFiles);
        messages.add(ChatMessage(role: 'system', content: fileContext));
      }
    } catch (e, st) {
      _logSafeRun('附属文件注入失败不阻断主流程', e, st);
    }
  }

  /// 5.2 helper：从 primaryRef 推 manuscriptId
  Future<String?> _deriveManuscriptId(ReferenceItem? primaryRef) async {
    if (primaryRef == null) return null;
    if (primaryRef.refType == 'manuscript') return primaryRef.refId;
    if (primaryRef.refType == 'chapter') {
      final chapter = await _chapterRepo.getChapter(primaryRef.refId);
      return chapter?.manuscriptId;
    }
    return null;
  }

  // ════════════════════════════════════════════════════════════════
  // injectChapterObservations helpers (7)
  // ════════════════════════════════════════════════════════════════

  /// §5.1.2：声线漂移检测 + 提示注入（L3 style_fingerprint → L1 实时提示）
  Future<void> _injectVoiceDriftObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final current = extractStyleFingerprint(chapter.content);
      if (current == null) return;
      final baseline = await _studentModelRepo.getStyleFingerprint(sessionId);
      final hints = (baseline == null || baseline.sentencesCount == 0)
          ? const <String>[]
          : detectVoiceDrift(baseline, current);
      if (hints.isEmpty) {
        await _studentModelRepo.updateStyleFingerprint(sessionId, current);
      } else {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(
          ChatMessage(
            role: 'system',
            content: _diagnosisCommitter.buildDriftHintContext(hints),
          ),
        );
      }
    } catch (e, st) {
      _logSafeRun('漂移检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.3：时序矛盾冲突观察（A6 首步）
  Future<void> _injectConflictObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_characterFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final facts = await _characterFactRepo.listCharacters(
        chapter.manuscriptId,
      );
      if (facts.isEmpty) return;
      // C78 批次2b（§5.3）：改走共享判据入口——先按身份合并（别名行不漏检），
      // 再检测；摘录仍在本地填（AI 侧用当前诊断章节正文，与判据刻意分离）。
      // 逐行等价于原 .map() 构造 inputs + detectCharacterConflicts + 填 excerpt，
      // 零行为变更，唯一差别是**先做了身份合并**（原逻辑漏掉的一环）。
      final raw = detectConflictsForFacts(facts);
      final observations = fillConflictExcerpts(raw, chapter.content);
      final ctx = buildConflictObservationsContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('冲突检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.3b：设定层不一致观察（批次 E1-b-2，ADR-C93）
  ///
  /// 与 §5.1.3 的 F05 时序矛盾**并列而独立**：世界观是**规则**、天然带例外
  /// （「灵气稀薄」+「此地有灵脉」是层次不是矛盾），套 F05 判据必产幽灵矛盾
  /// （ADR-C93 D1）。故走独立判据 [detectConflictsForWorlds]。
  ///
  /// 去向**只有 AI 上下文**（ADR-C93 Q4）：不挂 P 编号、不产症候、不进诊断
  /// 面板——判据未经实测，先让 AI 复核兜底，可见化等误报率数据。
  ///
  /// **通路现状**（C3 订正：旧注释「world_fact 当前无生产写入方、恒在
  /// `worlds.isEmpty` 早退」已过时）：world_fact 现已有生产写入方 ——
  /// `WorldEditorService.upsertWorld`、详情页「＋追加设定」、设定正文提炼。
  /// 故本方法**有数据时会真出观察项**，不再恒空；空稿仍在 `worlds.isEmpty` 早退。
  Future<void> _injectWorldSettingObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_worldFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final worlds = await _worldFactRepo.listWorlds(chapter.manuscriptId);
      if (worlds.isEmpty) return;
      // 分级供给 L1（世界观侧，2026-09-17）：命中主题展开 + 命中矛盾 +
      // 冷元信息，替代原「每轮全量检测」——成本随对话复杂度而非库容增长
      // （母备忘 §2.3 成本模型）。
      // ADR-C106 A7：本轮用户消息即入参 content。注入发生在历史追加之前
      //（chat_service._finalizeSendContext），此刻 messages 里没有任何 user
      // 消息，故 _lastUserText(messages) 恒空——L1 用户点名匹配因此静默失效。
      final userText = content;
      final hits = matchHitWorlds(
        chapterContent: chapter.content,
        userText: userText,
        worlds: worlds,
      );
      final hitWorlds = [
        for (final w in worlds)
          if (hits.contains(w.name)) w,
      ];
      final ctx = buildWorldHitContext(
        hitNames: hits,
        worlds: worlds,
        conflicts: detectConflictsForWorlds(
          hitWorlds,
          // 2026-12-11：断言 evidence 必须逐字落在本章正文里才参与检测
          // （共享判据 `evidenceInChapter`）。跨章断言的摘录在本章正文里
          // 核不上 ⇒ 不参与 —— 这正是「引文作者对、章标错」那类错位的出口。
          chapterText: chapter.content,
        ),
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('设定层检测失败不阻断主流程', e, st);
    }
  }

  /// 「其他」开放容器（设定资料库第二批）：勾选参与诊断的条目注入。
  ///
  /// 用户逐条勾选 participate 后才注入（默认零注入）；克制预算
  /// （5 条封顶 + 每条正文 120 字截断，见 buildParticipatingSettingsContext）。
  Future<void> _injectParticipatingSettings({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：与 hit/world 同类守卫——「参与诊断」段只在诊断轮注入，
    // 纯教学轮不进（语义即诊断语境，且每轮注入徒增 token、扰动缓存前缀）。
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _settingEntryRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final entries = await repo.listParticipating(chapter.manuscriptId);
      if (entries.isEmpty) return;
      final ctx = buildParticipatingSettingsContext(
        entries
            .map(
              (e) => (
                category: e.category,
                name: e.name,
                description: e.description,
              ),
            )
            .toList(),
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('自定义设定注入失败不阻断主流程', e, st);
    }
  }

  /// 分级供给 L1（设定资料库第二批）：正文命中实体的设定全量展开。
  ///
  /// 本轮正文/用户消息精确匹配人物名（name ∪ aliases）→ 该实体断言全量
  /// 展开；冷实体零注入 + 「设定库共 N 条」元信息（立项备忘 §2.3）。
  Future<bool> _injectHitSettings({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return false;
    if (primaryRef?.refType != 'chapter') return false;
    final repo = _characterFactRepo;
    if (repo == null) return false;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return false;
      final characters = await repo.listCharacters(chapter.manuscriptId);
      if (characters.isEmpty) return false;
      // ADR-C106 A7：同 _injectWorldSettingObservation——本轮 userText=content
      //（历史在注入后才追加，messages 此刻无 user 消息）。
      final userText = content;
      final hits = matchHitEntities(
        chapterContent: chapter.content,
        userText: userText,
        characters: characters,
      );
      final ctx = buildHitSettingsContext(
        hitNames: hits,
        characters: characters,
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
        return true;
      }
    } catch (e, st) {
      _logSafeRun('设定命中展开失败不阻断主流程', e, st);
    }
    return false;
  }

  /// 分级供给 L2（用户钉选）：L1 无命中时的退化层。
  ///
  /// 学员钉住角色的核心断言名片注入（母备忘 §2.3：实体识别失败时
  /// 退到这里，不退化为空上下文）。仅 active 角色；降级不阻断。
  Future<void> _injectPinnedCards({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final pinned = await repo.listPinned(chapter.manuscriptId);
      final ctx = buildPinnedCardsContext(pinned);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('钉选名片注入失败不阻断主流程', e, st);
    }
  }

  /// 分级供给 L2（热度驻留）：近 [kHotWindowMessages] 条学员消息中被
  /// 反复提及的人物 → Top N 名片（母备忘 §2.3：代词/昵称兜底）。
  ///
  /// 热度**无状态推导**（历史 user 消息即历史正文）；降级不阻断。
  Future<void> _injectHotCards({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final characters = await repo.listCharacters(chapter.manuscriptId);
      if (characters.isEmpty) return;
      // ADR-C106 A7：热度不再从 messages 扫 user（注入时刻 messages 无 user，
      // 历史在注入后才追加）。改为「本轮 content + 下传的历史 user 文本」，
      // 仍按 kHotWindowMessages 截断（recent[0]=本轮，其后为更早历史）。
      final recent = <String>[
        if (content.trim().isNotEmpty) content,
        ...priorUserTexts.where((t) => t.trim().isNotEmpty),
      ].take(kHotWindowMessages).toList();
      final hotNames = computeHotEntities(
        recentUserTexts: recent,
        characters: characters,
      );
      final byName = {for (final c in characters) c.name: c};
      final hot = [
        for (final n in hotNames)
          if (byName[n] != null) byName[n]!,
      ];
      final ctx = buildHotCardsContext(hot);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('热度名片注入失败不阻断主流程', e, st);
    }
  }

  /// 设定资料库第二批：负断言注入（拒绝即负断言）。
  ///
  /// 学员在角色标签页勾选「参与诊断」的拒绝断言 → 以「这扇门不能开」形态
  /// 注入诊断上下文（防矛盾）。默认零注入，勾选才注入。
  Future<void> _injectNegativeAssertions({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final items = await repo.listNegativeAssertions(chapter.manuscriptId);
      if (items.isEmpty) return;
      final ctx = buildNegativeAssertionsContext([
        for (final (row, a) in items)
          NegativeFact(
            entity: row.name,
            attribute: a.attribute,
            value: a.value,
          ),
      ]);
      if (ctx.isNotEmpty) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('负断言注入失败不阻断主流程', e, st);
    }
  }

  /// §5.1.4：因果链断裂观察
  Future<void> _injectCausalityObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_eventFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final events = await _eventFactRepo.listEvents(chapter.manuscriptId);
      if (events.isEmpty) return;
      final inputs = events
          .map(
            (e) => (
              name: e.name,
              chapter: e.chapter,
              eventType: e.eventType,
              causeEventId: e.causeEventId,
              effectEventId: e.effectEventId,
              // C78 批次2b（§5.3）：EventFact.stale 是 **int**（SQLite 布尔惯例，
              // drift 生成为 `final int stale`），typedef 定的是 bool，故显式转换。
              stale: e.stale != 0,
            ),
          )
          .toList();
      final raw = detectCausalityBreaks(inputs);
      final observations = raw
          .map(
            (o) => CausalityBreakObservation(
              name: o.name,
              chapter: o.chapter,
              eventType: o.eventType,
              description: o.description,
              excerpt: findKeywordExcerpt(chapter.content, o.name),
            ),
          )
          .toList();
      final ctx = buildCausalityBreakContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('因果链检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.5：情节闭环观察
  Future<void> _injectSubplotClosureObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_subplotFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final subplots = await _subplotFactRepo.listSubplots(
        chapter.manuscriptId,
      );
      if (subplots.isEmpty) return;
      // A8：现存章节 sortOrder 集合 —— 引入章已被删的「幽灵支线」先剔除，
      // 否则其 introducedKey 指向不存在的章，被误算成「引入后 N 章未回收」。
      final existingChapters = await _chapterRepo.listChapters(
        chapter.manuscriptId,
      );
      final existingSortOrders = existingChapters
          .map((c) => c.sortOrder)
          .toSet();
      final inputs = dropGhostIntroducedSubplots(
        _subplotInputs(subplots),
        existingSortOrders,
      );
      if (inputs.isEmpty) return;
      final raw = detectUnclosedSubplots(
        inputs,
        currentChapter: chapter.sortOrder,
      );
      final observations = _attachSubplotExcerpts(raw, chapter.content);
      final ctx = buildSubplotClosureContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('情节闭环检测失败不阻断主流程', e, st);
    }
  }

  /// 检测器输出补「关键词摘录」→ 最终观察列表（R-019 拆出）。
  List<UnclosedSubplotObservation> _attachSubplotExcerpts(
    List<UnclosedSubplotObservation> raw,
    String chapterContent,
  ) {
    return raw
        .map(
          (o) => UnclosedSubplotObservation(
            name: o.name,
            introducedChapter: o.introducedChapter,
            currentChapter: o.currentChapter,
            description: o.description,
            excerpt: findKeywordExcerpt(chapterContent, o.name),
          ),
        )
        .toList();
  }

  /// 支线行 → F11 检测器输入（`N12-F3b` / `ADR-C96`）。
  ///
  /// ★ 身份与展示值**分开传**：减法判据吃 [SubplotFactInput.introducedSortOrder]
  ///   （= `subplot_fact.introduced_chapter_sort_order`）；存量行该列为 null ⇒
  ///   检测器退回 [SubplotFactInput.introducedChapter]。描述文案仍用 AI 原报的
  ///   那个数 —— phase 1 不改任何可见输出。
  /// 独立成方法（而非内联 `.map`）：它承载了一条**语义**（两个数不同义），
  /// 内联时只能以注释形式飘在列表字面量里。
  List<SubplotFactInput> _subplotInputs(List<SubplotFact> rows) {
    return [
      for (final s in rows)
        (
          name: s.name,
          introducedChapter: s.introducedChapter,
          resolvedChapter: s.resolvedChapter,
          introducedSortOrder: s.introducedChapterSortOrder,
        ),
    ];
  }

  /// §5.1.6：基础文法观察
  Future<void> _injectGrammarObservation({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final issues = detectGrammarLexicalIssues(chapter.content);
      final ctx = buildGrammarLexicalContext(issues);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('基础文法检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.7：对话标签观察
  Future<void> _injectDialogueTagObservation({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final issues = detectDialogueTagIssues(chapter.content);
      final ctx = buildDialogueTagContext(issues);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('对话标签检测失败不阻断主流程', e, st);
    }
  }

  // ════════════════════════════════════════════════════════════════
  // injectDiagnosisLock helpers (6)
  // ════════════════════════════════════════════════════════════════

  /// 6.1 focus-resolver 6 项校验门控
  Future<_FocusResolveResult> _resolveTrainingFocus({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required BeginnerLevel? beginnerLevel,
    String? trainingSyndromeId,
  }) async {
    final aiSuggestedFocusId = await _diagnosisRepo.getLatestTeachingFocus(
      sessionId,
    );
    final focusHistory = await _buildFocusHistory(sessionId);
    // ADR-C116 A2（v2）：directExplain 全貌清单只在 AI 上一条回复，messages 尚未追加历史，故自取会话库；失败返回 null 不阻断主流程。
    final recentText = await _recentAssistantListText(sessionId);
    final userFocusOverride = trainingSyndromeId?.isNotEmpty == true
        ? trainingSyndromeId
        : _parseUserFocusFromMessage(content, activeProblems, recentText);
    final focusProblems = _toFocusProblems(activeProblems);
    final focusHistoryEntries = focusHistory
        .map(
          (h) => focus.FocusHistoryEntry(
            focusId: h.focusId,
            timestamp: h.timestamp,
          ),
        )
        .toList();
    final focusInput = focus.ResolveFocusInput(
      problems: focusProblems,
      aiSuggestedFocusId: aiSuggestedFocusId,
      userFocusOverride: userFocusOverride,
      subphase: currentSubphase,
      focusHistory: focusHistoryEntries,
      studentSkillLevel: skillLevelForBeginner(beginnerLevel),
    );
    return _invokeArbiterAndWrap(
      sessionId: sessionId,
      activeProblems: activeProblems,
      focusInput: focusInput,
    );
  }

  /// D3：调用 teaching_arbiter 并把结果包成 _FocusResolveResult（R-019 拆出）
  ///
  /// arbiter 内部按 3 阀顺序调；守「不触 R-027」边界——shouldTeach 字段
  /// 不闸门注入路径，仅作 trace + D3.5/D7 闸门预留位
  Future<_FocusResolveResult> _invokeArbiterAndWrap({
    required String sessionId,
    required List<ActiveProblemView> activeProblems,
    required focus.ResolveFocusInput focusInput,
  }) async {
    final arbitration = await arbitrate(
      ArbitrationInput(
        syndromes: _toSyndromes(activeProblems),
        focusInput: focusInput,
        studentModelRepo: _studentModelRepo,
        sessionId: sessionId,
        activeProblems: activeProblems,
        diagnosisRepo: _diagnosisRepo,
      ),
    );
    return _FocusResolveResult(
      activatedFocusId: arbitration.focusOutput.activatedFocusId,
      source: arbitration.focusOutput.source,
      reason: arbitration.focusOutput.reason,
      rejectReason: arbitration.focusOutput.rejectReason,
      trainingInput: arbitration.trainingInput,
    );
  }

  /// D3：ActiveProblemView → Syndrome 转换（供 shouldTriggerTeacherForDiagnosis）
  ///
  /// ActiveProblemView 不携带 evidence/explanation，但 shouldTriggerTeacherForDiagnosis
  /// 只看 severity + syndromes.length，缺字段不影响结果。
  List<Syndrome> _toSyndromes(List<ActiveProblemView> activeProblems) {
    return activeProblems
        .map(
          (p) => Syndrome(
            syndromeId: p.syndromeId,
            name: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            evidence: const [],
            explanation: '',
          ),
        )
        .toList();
  }

  /// ActiveProblemView → FocusProblem 转换（R-019 行数止血）
  List<FocusProblem> _toFocusProblems(List<ActiveProblemView> activeProblems) {
    return activeProblems
        .map(
          (p) => FocusProblem(
            syndromeId: p.syndromeId,
            syndromeName: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            confirmationStatus:
                ConfirmationStatus.fromString(p.confirmationStatus) ??
                ConfirmationStatus.suspected,
            status: 'active',
            confirmedAt: p.confirmedAt,
            // 治理续批第二批（2026-10-20 · R-027 批准）：形态两要素透传。
            formFactCount: p.formFactCount,
            formStructure: p.formStructure,
          ),
        )
        .toList();
  }

  /// 6.2：focus 拒绝原因注入
  void _injectFocusRejectionContext({
    required List<ChatMessage> messages,
    required String? rejectReason,
  }) {
    if (rejectReason == null) return;
    messages.add(
      ChatMessage(role: 'system', content: '# Focus 切换提示\n\n$rejectReason'),
    );
  }

  /// 6.3 上半段：训练介入级别注入（D3 复发 + 7.2 表现感知）
  Future<void> _injectInterventionLevel({
    required String sessionId,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
  }) async {
    try {
      final performance = await computeTrainingPerformance(
        _studentModelRepo,
        sessionId,
        focusSyndromeId,
      );
      final trainingCount = performance?.totalCount ?? 0;
      final relapse = await _resolveRelapseSignal(focusSyndromeId);
      final currentSeverity =
          Severity.fromString(focusProblem.severity) ?? Severity.l2;
      final intervention = interventionLevelForTrainingCount(
        trainingCount,
        currentSeverity: currentSeverity,
        relapse: relapse,
        performance: performance,
      );
      final adjustmentNote = _buildInterventionAdjustmentNote(
        trainingCount: trainingCount,
        currentSeverity: currentSeverity,
        relapse: relapse,
        performance: performance,
      );
      messages.add(
        ChatMessage(
          role: 'system',
          content: _formatInterventionLevelMessage(
            trainingCount: trainingCount,
            intervention: intervention,
            adjustmentNote: adjustmentNote,
          ),
        ),
      );
    } catch (e, st) {
      _logSafeRun('训练评估注入失败不阻断主流程', e, st);
    }
  }

  /// 6.3 上半段 helper：复发信号查询失败降级 false
  Future<bool> _resolveRelapseSignal(String focusSyndromeId) async {
    try {
      return await _diagnosisRepo.hasResolvedHistory(focusSyndromeId);
    } catch (e, st) {
      _logSafeRun('复发信号查询失败降级 false', e, st);
      return false;
    }
  }

  /// 6.3 上半段 helper：训练介入级别消息内容
  String _formatInterventionLevelMessage({
    required int trainingCount,
    required InterventionLevel intervention,
    required String adjustmentNote,
  }) {
    final adjLine = adjustmentNote.isEmpty ? '' : '$adjustmentNote\n';
    return '# 训练介入级别（逐步撤除脚手架）\n\n'
        '本症候已训练 $trainingCount 次，本轮采用介入级别：'
        '${intervention.value}（${intervention.label}）。'
        '$adjLine'
        '按级别组织训练：\n'
        '- I do：给完整示范参考 + 常见错误提醒 + 自查锚点，让学员先看懂\n'
        '- We do：常见错误提醒 + 自查锚点保留，示范改为引导方向，学员动手写为主\n'
        '- You do：只给自查锚点，不做示范，学员独立练习 + 你来点评\n'
        '（本注入是参考输入，具体执行由你按学员情况判断）';
  }

  /// 7.2（批次16）：介入级别修正原因说明（ADR-C74 K-7 由 chat_service 迁入）。
  ///
  /// D3（复发/L3）或 performance_gate（G1-G5）命中时返回一句说明，
  /// 供介入级别注入消息标注修正原因，帮助 AI 校准教学力度；未命中返回空串。
  /// 规则顺序与 interventionLevelForTrainingCount 完全一致（D3 > G1 > G2 > G3 > 次数 > G4 > G5）。
  String _buildInterventionAdjustmentNote({
    required int trainingCount,
    required Severity currentSeverity,
    required bool relapse,
    required TrainingPerformance? performance,
  }) {
    if (relapse) return '（本轮因复发回退脚手架到 I do）';
    if (currentSeverity == Severity.l3) {
      return '（本轮因严重度 L3 回退脚手架到 I do）';
    }
    if (performance == null) return '';

    final base = trainingCount >= 4
        ? InterventionLevel.youDo
        : trainingCount >= 2
        ? InterventionLevel.weDo
        : InterventionLevel.iDo;

    if (performance.consecutiveFails >= 3) {
      return '（连续 ${performance.consecutiveFails} 次未达标，回退脚手架到 I do）';
    }
    if (performance.passRate < 0.5 && base != InterventionLevel.iDo) {
      final pct = (performance.passRate * 100).round();
      return '（历史达标率 $pct%，回退脚手架一档）';
    }
    if (performance.consecutiveFails >= 2 && base == InterventionLevel.youDo) {
      return '（最近两次未达标，暂不进入独立练习）';
    }

    if (base == InterventionLevel.iDo &&
        performance.totalCount >= 1 &&
        performance.consecutivePasses == performance.totalCount) {
      return '（首次训练即通过，提前进入引导练习）';
    }
    if (base == InterventionLevel.weDo &&
        performance.totalCount >= 2 &&
        performance.consecutivePasses == performance.totalCount) {
      return '（连续训练全部通过，提前进入独立练习）';
    }

    return '';
  }

  /// 6.3 下半段：训练评估上下文（FSM 迁移 + 知识库 + few-shot）
  ///
  /// 调度器：try 包裹两个独立子任务（FSM+context + 知识库+few-shot），
  /// 任一失败不阻断另一。
  Future<void> _injectTrainingEvaluationContext({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    // D3：arbiter 已算好的 trainingInput；fallback 时为 null，
    // 由 _injectTrainingFsmAndContext 重新调 buildTrainingInputForActiveSyndrome
    EvaluationSummaryInput? trainingInput,
  }) async {
    try {
      await _injectTrainingFsmAndContext(
        sessionId: sessionId,
        currentSubphase: currentSubphase,
        focusSyndromeId: focusSyndromeId,
        focusProblem: focusProblem,
        messages: messages,
        trainingInput: trainingInput,
      );
    } catch (e, st) {
      _logSafeRun('训练上下文构建失败不阻断主流程', e, st);
    }
    await _injectTrainingKnowledge(
      focusSyndromeId: focusSyndromeId,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 6.3 子任务 A：buildTrainingInput + FSM 迁移写回 + contextInjection 注入
  ///
  /// D3：若 arbiter 已算好 [trainingInput]（activatedFocusId 路径），直接复用；
  /// 若为 null（fallback syndromeId 路径，activatedFocusId 原为空），回退到
  /// 原始 `buildTrainingInputForActiveSyndrome` 调用——守「字节级一致」边界。
  Future<void> _injectTrainingFsmAndContext({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
    EvaluationSummaryInput? trainingInput,
  }) async {
    final effectiveTrainingInput =
        trainingInput ??
        await buildTrainingInputForActiveSyndrome(
          _studentModelRepo,
          sessionId,
          focusSyndromeId,
          ActiveProblemMeta(
            currentSeverity:
                Severity.fromString(focusProblem.severity) ?? Severity.l2,
          ),
          // v19：传 DiagnosisRepo 让 startingTeachingState 优先读持久化起点
          diagnosisRepo: _diagnosisRepo,
        );
    if (effectiveTrainingInput == null) return;
    final summary = buildEvaluationSummary(
      focusSyndromeId,
      effectiveTrainingInput,
    );
    await _persistFsmTransitionOnMastered(
      sessionId: sessionId,
      focusSyndromeId: focusSyndromeId,
      summary: summary,
      trainingInput: effectiveTrainingInput,
      focusProblem: focusProblem,
      currentSubphase: currentSubphase,
    );
    if (summary.contextInjection.isNotEmpty) {
      messages.add(
        ChatMessage(role: 'system', content: summary.contextInjection),
      );
    }
  }

  /// 6.3 子任务 A 续：FSM 状态机迁移写回 DB（mastered → 立即解锁 + 总结卡）
  Future<void> _persistFsmTransitionOnMastered({
    required String sessionId,
    required String focusSyndromeId,
    required EvaluationSummary summary,
    required EvaluationSummaryInput trainingInput,
    required ActiveProblemView focusProblem,
    required TeachingSubphase? currentSubphase,
  }) async {
    if (summary.teachingState == trainingInput.teachingState) return;
    if (summary.teachingState == TeachingState.mastered &&
        currentSubphase == TeachingSubphase.feedback) {
      return;
    }
    if (summary.teachingState == TeachingState.mastered &&
        !await _masteryGate.canMaster(sessionId, focusSyndromeId)) {
      return;
    }
    try {
      await _diagnosisRepo.updateTeachingState(
        sessionId,
        focusSyndromeId,
        summary.teachingState.value,
      );
      if (summary.teachingState != TeachingState.mastered) return;
      try {
        await _diagnosisRepo.resolveSyndromesBatch(sessionId, [
          focusSyndromeId,
        ]);
      } catch (e, st) {
        _logSafeRun('resolveSyndromesBatch 内层', e, st);
      }
      // B1：达标→解锁同时插入阶段总结卡
      await insertPhaseSummaryOnMastered(
        sessionId,
        focusSyndromeId,
        focusProblem.syndromeName,
        trainingInput.passRateInput.totalCount,
      );
    } catch (e, st) {
      _logSafeRun('FSM updateTeachingState 外层', e, st);
    }
  }

  /// 6.3 子任务 B：注入训练教学知识 + few-shot 借鉴
  Future<void> _injectTrainingKnowledge({
    required String focusSyndromeId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    try {
      final trainingKnowledge = getTrainingContent([focusSyndromeId]);
      if (trainingKnowledge.isNotEmpty) {
        markStage(BudgetStageNames.trainingKnowledge);
        messages.add(ChatMessage(role: 'system', content: trainingKnowledge));
      }
      final fewShot = getTrainingFewShot([focusSyndromeId]);
      if (fewShot.isNotEmpty) {
        messages.add(ChatMessage(role: 'system', content: fewShot));
      }
    } catch (e, st) {
      _logSafeRun('知识库注入失败不阻断主流程', e, st);
    }
  }

  /// 6.4：L3 结构化症候详情（含文笔画像旁路路由 + B 档症候历史注入）
  ///
  /// 内部 2 个 await（拉取 latestStyleProfile、症候历史追踪），其后
  /// routeStyleTechniques / formatStyleTechniqueSection /
  /// buildStructuredSyndromeContext / formatSyndromeHistory 全同步。
  Future<void> _injectStructuredSyndromeContext({
    required String sessionId,
    required List<ActiveProblemView> activeProblems,
    required _FocusResolveResult focusResult,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // P0-3：从 teaching_history 读最近质疑理由，带给 LLM（避免系统按同样依据再报同一条）。
    final disputeReasons = await _loadRecentDisputeReasons(sessionId);
    final activeSyndromeViews = activeProblems
        .map(
          (p) => ActiveSyndromeView(
            syndromeId: p.syndromeId,
            syndromeName: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            confirmationStatus:
                ConfirmationStatus.fromString(p.confirmationStatus) ??
                ConfirmationStatus.suspected,
            disputeReason: disputeReasons[p.syndromeId],
          ),
        )
        .toList();
    // 文笔画像旁路路由（fire-and-forget try/catch——失败不阻断主流程）
    String? styleTechniqueSection;
    try {
      final latestStyleProfile = await _studentModelRepo
          .getLatestStyleProfile();
      final suggestion = routeStyleTechniques(
        styleProfile: latestStyleProfile,
        activeProblems: activeSyndromeViews,
        masteredTechniqueIds: deriveMasteredTechniqueIds(activeProblems),
        focusSyndromeId: focusResult.activatedFocusId,
      );
      styleTechniqueSection = formatStyleTechniqueSection(suggestion);
    } catch (e, st) {
      _logSafeRun('文笔画像旁路路由失败不阻断主流程', e, st);
    }
    final structuredContext = buildStructuredSyndromeContext(
      activeSyndromeViews,
      activeFocus: ActiveFocusContext(
        focusId: focusResult.activatedFocusId,
        source: _mapFocusSource(focusResult.source),
        reason: focusResult.reason,
      ),
      styleTechniqueSection: styleTechniqueSection,
    );
    markStage(BudgetStageNames.l3Structure);
    messages.add(ChatMessage(role: 'system', content: structuredContext));
    await _injectSyndromeHistory(sessionId, messages);
  }

  /// P0-3：读 teaching_history 最近 N 条 disputed 记录，提取 disputeReason 按 syndromeId 映射。
  /// 失败静默降级（不影响主注入链）。
  Future<Map<String, String>> _loadRecentDisputeReasons(
    String sessionId,
  ) async {
    try {
      final history = await _studentModelRepo.getTeachingHistory(sessionId);
      final result = <String, String>{};
      for (final rec in history) {
        if (rec['action'] != 'disputed') continue;
        final reason = rec['disputeReason'];
        if (reason is! String || reason.isEmpty) continue;
        final ids = rec['syndromes'];
        if (ids is List) {
          for (final id in ids) {
            if (id is String && id.isNotEmpty) result[id] = reason;
          }
        }
      }
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  /// B 档：注入跨轮次症候历史（出现次数/趋势），让 AI 在回复中引用
  /// 「第 N 次出现 / 较上次好转」。加载失败静默——历史是增强不是依赖。
  Future<void> _injectSyndromeHistory(
    String sessionId,
    List<ChatMessage> messages,
  ) async {
    try {
      final tracker = SyndromeTracker(_diagnosisRepo);
      final tracked = await tracker.loadSyndromeTrends(sessionId);
      final section = formatSyndromeHistory(tracked);
      if (section.isEmpty) return;
      messages.add(ChatMessage(role: 'system', content: section));
    } catch (e, st) {
      _logSafeRun('症候历史注入失败不阻断主流程', e, st);
    }
  }

  /// 6.5：学员技能层级软引导
  void _injectStudentSkillLevelGuidance({
    required BeginnerLevel? beginnerLevel,
    required List<ChatMessage> messages,
  }) {
    final studentSkillLevel = skillLevelForBeginner(beginnerLevel);
    if (studentSkillLevel == null) return;
    messages.add(
      ChatMessage(
        role: 'system',
        content:
            '# 学员技能层级\n\n'
            '学员当前技能层级：${studentSkillLevel.value} ${studentSkillLevel.label}。\n'
            '反馈建议：优先给当前层级+1 以内的问题做重点反馈；'
            '若诊断出更高层级的问题可以提及，但作为次要项，不要一次展开超出学员理解范围的内容。',
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════
  // injectDiagnosisLock focus 系列 helper (3)
  // ════════════════════════════════════════════════════════════════

  /// 构建 focus 历史条目（从诊断历史提取最近 N 条 focus_id）
  Future<List<_FocusHistoryItem>> _buildFocusHistory(String sessionId) async {
    try {
      final diagnoses = await _diagnosisRepo.listDiagnosisHistory(sessionId);
      final threshold = FocusSwitch.threshold;
      final items = <_FocusHistoryItem>[];
      for (final d in diagnoses.take(threshold)) {
        final focusId = d.currentTeachingFocusId;
        if (focusId != null && focusId.isNotEmpty) {
          items.add(
            _FocusHistoryItem(focusId: focusId, timestamp: d.timestamp),
          );
        }
      }
      return items;
    } catch (e, st) {
      _logSafeRun('buildFocusHistory 失败', e, st);
      return [];
    }
  }

  /// 从用户消息解析 focus 切换意图。
  ///
  /// ADR-C116 A2（v2）：旧 P 码显式正则保持优先不变；其后追加
  /// ① 从 AI 上一条 assistant 消息还原「序号→P码」映射（学员「第 N 个/条/项」，
  ///    与学员亲眼所见列表严格同源，不依赖 activeProblems 顺序）；
  /// ② 症候真名别名包含匹配（唯一命中才返回）。
  /// 解析决策整体下沉为纯函数 [resolveUserSyndromeFocus]；
  /// 返回 logReason（看似做选择但解析失败）时经 [_logSafeRun] 留痕——
  /// 此前静默回退 AI 建议、学员选择被替换且无任何痕迹（R-009 主权缺口）。
  String? _parseUserFocusFromMessage(
    String content,
    List<ActiveProblemView> activeProblems,
    String? recentAssistantText,
  ) {
    final r = resolveUserSyndromeFocus(
      content: content,
      activeProblems: activeProblems,
      recentAssistantText: recentAssistantText,
    );
    if (r.logReason != null) {
      _logSafeRun('学员焦点解析失败', r.logReason!, StackTrace.empty);
    }
    return r.focusId;
  }

  /// ADR-C116 A2（v2）：取会话最近一条 assistant 消息文本。
  ///
  /// directExplain 全貌清单只出现在 AI 上一条回复中；注入编排时 messages
  /// 尚未追加历史（历史在 step 7 才拼上），故此处直取会话库。
  /// 读取失败静默返回 null（序数映射随之整体跳过，回退旧行为）。
  Future<String?> _recentAssistantListText(String sessionId) async {
    try {
      final messages = await _sessionRepo.listMessages(sessionId);
      for (var i = messages.length - 1; i >= 0; i--) {
        final m = messages[i];
        if (m.role == 'assistant') return m.content;
      }
      return null;
    } catch (e, st) {
      _logSafeRun('读取最近 assistant 清单失败不阻断主流程', e, st);
      return null;
    }
  }

  /// 映射 focus-resolver 的 FocusSource 到 chat_context_builder 的 FocusSource
  FocusSource _mapFocusSource(focus.FocusSource source) {
    switch (source) {
      case focus.FocusSource.aiSuggested:
        return FocusSource.aiSuggested;
      case focus.FocusSource.userOverride:
        return FocusSource.userOverride;
      case focus.FocusSource.fallback:
        return FocusSource.fallback;
      case focus.FocusSource.none:
        return FocusSource.none;
    }
  }

  /// 选取焦点症候对应的 ActiveProblemView
  ActiveProblemView? _pickFocusProblem(
    List<ActiveProblemView> activeProblems,
    String? focusSyndromeId,
  ) {
    if (activeProblems.isEmpty) return null;
    final sid = focusSyndromeId ?? activeProblems.first.syndromeId;
    return activeProblems.where((p) => p.syndromeId == sid).firstOrNull;
  }

  // ════════════════════════════════════════════════════════════════
  // B1 阶段总结卡（公开 API，供 ChatService._handleTrainingResult 在 K-9 收尾前
  // 仍走本编排器；K-9 完成后改由 DiagnosisFlowHandler 注入此处）
  // ════════════════════════════════════════════════════════════════

  /// 阶段总结卡（B1）：某症候训练达标 mastered 时插入（公开，供外部诊断链路调用）
  ///
  /// 内部仍被 [_injectDiagnosisLock] 调用（聚类 A 跟随 helper），
  /// 同时供 ChatService._handleTrainingResult 暂用（K-9 收尾后改由
  /// DiagnosisFlowHandler 持此引用，本类不再被 ChatService 委派）。
  Future<void> insertPhaseSummaryOnMastered(
    String sessionId,
    String syndromeId,
    String syndromeName,
    int trainingCount,
  ) async {
    try {
      await insertPhaseSummaryCard(
        _sessionRepo,
        sessionId,
        PhaseSummaryCardPayload(
          result: 'passed',
          resolvedSyndromeCount: 1,
          trainingCount: trainingCount,
          trend: 'improving',
          syndromeChanges: [
            SyndromeChangeItem(
              syndromeId: syndromeId,
              syndromeName: syndromeName,
              trend: 'improving',
            ),
          ],
        ),
      );
    } catch (e, st) {
      _logSafeRun('阶段总结卡插入失败不阻断主流程', e, st);
    }
  }

  /// SafeRun 降级统一留痕（CR-53）。
  ///
  /// 本类的失败路径一律「不阻断主流程」——异常已被 catch 处理、不会上抛，
  /// 按 V1.4 P0-2 处置判据缺的是**留痕**不是捕获。此前只有 debugPrint，
  /// 而 release 构建不输出 → 生产环境这些降级全程静默、无法归因。
  /// 保留 debugPrint（开发期即时可见）+ captureError 落 error_logs。
  /// 同模式实现见 diagnosis_committer.dart:142 / diagnosis_flow_handler.dart:198
  /// —— 3 份分散实现本批先不抽公用 helper（ADR 待立），逐文件独立维护。
  void _logSafeRun(String stage, Object e, StackTrace s) {
    debugPrint('[SafeRun] $stage: $e');
    ErrorHandler.instance.captureError(
      level: 'error',
      category: 'database',
      message: '[SafeRun] $stage: $e',
      stack: s.toString(),
    );
  }
}

/// 内部 focus 历史条目
class _FocusHistoryItem {
  final String focusId;
  final int timestamp;
  const _FocusHistoryItem({required this.focusId, required this.timestamp});
}

/// 内部 focus 解析结果（focus-resolver → 主流程）
class _FocusResolveResult {
  final String? activatedFocusId;
  final focus.FocusSource source;
  final String reason;
  final String? rejectReason;

  /// D3：arbiter 一次算好的 trainingInput（_injectTrainingFsmAndContext 复用，
  /// 避免重复调用 buildTrainingInputForActiveSyndrome；守「不触 R-027」边界）
  final EvaluationSummaryInput? trainingInput;
  const _FocusResolveResult({
    required this.activatedFocusId,
    required this.source,
    required this.reason,
    required this.rejectReason,
    this.trainingInput,
  });
}

/// 诊断请求标记（章节诊断 prompt 的特征子串，
/// 声线漂移 / 冲突观察等统一命中条件）
const String _kDiagnosisRequestMarker = '写作诊断分析';

// ════════════════════════════════════════════════════════════════
// ADR-C116 A2（v2）：学员焦点选择序数/别名解析（纯函数，无仓储依赖）
// ════════════════════════════════════════════════════════════════

/// 学员焦点解析结果。
///
/// - focusId：命中的症候 P 码（null = 未命中，回退 AI 建议）。
/// - logReason：「看似学员在做选择但解析失败」的原因——调用方据此留痕；
///   null = 该消息根本不像焦点选择（常规对话，不留痕）。
typedef UserFocusResolution = ({String? focusId, String? logReason});

/// 解析学员本轮消息是否在做症候焦点选择（优先级按内容递增、互斥）：
///
/// 1. 旧 P 码显式正则优先（「先练 P005」），行为不变；P 码不在活跃集 → logReason。
/// 2. 序数映射：[recentAssistantText] 为 AI 上一条 assistant 消息（directExplain
///    全貌清单），逐行还原「序号→P码」；学员「第 N 个/条/项」→ map[N]；
///    越界或 P 码不在活跃集 → logReason。与学员亲眼所见列表严格同源，
///    不依赖 activeProblems 的 DB 排序（v2 自检定稿的前提）。
/// 3. 别名兜底：活跃症候真名作为子串出现在学员消息中，**唯一命中**才返回；
///    多命中 → logReason（多义不替学员决定）；零命中 = 不像选择，静默 null。
UserFocusResolution resolveUserSyndromeFocus({
  required String content,
  required List<ActiveProblemView> activeProblems,
  required String? recentAssistantText,
}) {
  final activeIds = activeProblems.map((p) => p.syndromeId).toSet();

  // ① 旧正则：显式 P 码优先（回归不变）
  final patterns = [
    RegExp(r'我想?先?(?:解决|练|练习|练练|练一下)\s*(P\d+)', caseSensitive: false),
    RegExp(r'先?(?:解决|练|练习|练练|练一下)(?:一练)?\s*(P\d+)', caseSensitive: false),
    RegExp(r'(?:聚焦|专注|主攻|重点练)\s*(P\d+)', caseSensitive: false),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(content);
    if (match != null && match.groupCount >= 1) {
      final id = match.group(1)!.toUpperCase();
      if (activeIds.contains(id)) return (focusId: id, logReason: null);
      return (focusId: null, logReason: 'P 码 $id 不在活跃症候集');
    }
  }

  // ② 序数映射（仅当 AI 上一条消息还原出编号清单时生效）
  final ordinalMap = parseSyndromeOrdinalList(recentAssistantText);
  if (ordinalMap.isNotEmpty) {
    final n = parseOrdinalNumber(content);
    if (n != null) {
      final mapped = ordinalMap[n];
      if (mapped != null && activeIds.contains(mapped)) {
        return (focusId: mapped, logReason: null);
      }
      return (focusId: null, logReason: '序数第$n 越界或 P 码不在活跃症候集');
    }
  }

  // ③ 别名包含匹配（唯一命中才返回）
  final nameHits = activeProblems
      .where(
        (p) =>
            p.syndromeName.trim().isNotEmpty &&
            content.contains(p.syndromeName),
      )
      .map((p) => p.syndromeId)
      .toList();
  if (nameHits.length == 1) return (focusId: nameHits.single, logReason: null);
  if (nameHits.length > 1) {
    return (focusId: null, logReason: '别名多命中：${nameHits.join(',')}');
  }
  return (focusId: null, logReason: null);
}

/// 从 AI 全貌清单文本逐行解析「序号. [P码] 名称」→ 1-based 序号→P码 映射。
///
/// 对应 prompt 格式（chat_service directExplain，本函数不改 prompt）：
/// `1. [P005] 名称——落在哪句`。行首容忍空白；分隔符 `.` 或 `、` 均接受。
Map<int, String> parseSyndromeOrdinalList(String? text) {
  if (text == null || text.isEmpty) return const {};
  final result = <int, String>{};
  final lineReg = RegExp(r'^\s*(\d+)[.、]\s*\[(P\d+)\]', caseSensitive: false);
  for (final line in const LineSplitter().convert(text)) {
    final m = lineReg.firstMatch(line);
    if (m == null) continue;
    final n = int.tryParse(m.group(1)!);
    if (n == null || n <= 0) continue;
    result[n] = m.group(2)!.toUpperCase();
  }
  return result;
}

/// 从学员消息提取「第 N」序数：阿拉伯数字 + 中文数字（一~九十九）。
int? parseOrdinalNumber(String content) {
  final m = RegExp(
    r'第\s*(\d+|[一二两三四五六七八九十]+)\s*(?:个|条|项|点|种|样)?',
  ).firstMatch(content);
  if (m == null) return null;
  final raw = m.group(1)!;
  final arabic = int.tryParse(raw);
  if (arabic != null) return arabic;
  return _chineseNumeralToInt(raw);
}

const Map<String, int> _kChineseDigitValue = {
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
};

int? _chineseNumeralToInt(String raw) {
  if (raw == '十') return 10;
  if (raw.length == 1) return _kChineseDigitValue[raw];
  final idx = raw.indexOf('十');
  if (idx < 0) return null;
  final tens = idx == 0 ? 1 : _kChineseDigitValue[raw[idx - 1]];
  final ones = idx == raw.length - 1 ? 0 : _kChineseDigitValue[raw[idx + 1]];
  if (tens == null || ones == null) return null;
  return tens * 10 + ones;
}
