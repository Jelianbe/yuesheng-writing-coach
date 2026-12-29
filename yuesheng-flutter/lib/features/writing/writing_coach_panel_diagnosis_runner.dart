// WritingCoachDiagnosisRunner — 诊断链路执行器（分块/单次编排、流式回调、取消/错误复位），能力经 WritingCoachPanelHost 注入，不用 part/extension。

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/app_state_repository.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../data/repositories/edit_diff_event_repository.dart';
import '../../data/repositories/event_fact_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../data/repositories/training_result_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/growth_dirty_signal.dart';
import '../../providers/session_providers.dart';
import '../../services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import '../../services/chat_service.dart';
import '../../services/diagnosis_failure_tracker.dart';
import '../../services/chapter_completion_querier.dart';
import '../../services/chapter_position.dart';
import '../../services/chapter_recap_wiring.dart';
import '../../services/discovery_card_payload.dart';
import '../../services/discovery_note.dart';
import '../../services/progressive_diagnosis.dart';
import '../../services/progressive_diagnosis_guard.dart';
import '../../services/session_harvest_assembler.dart';
import '../../services/story_structure_profile.dart';
import '../../services/verification_gate.dart';
import '../../types/teaching_types.dart';
import 'diagnosis_complete_snack.dart';
import 'writing_coach_panel_store.dart' show writingCoachStoreProvider;
import 'writing_coach_panel_host.dart';
import 'runner_progressive_steps.dart';

/// 诊断链路执行器（分块 + 单次 + 流式回调 + 取消/错误复位）。
class WritingCoachDiagnosisRunner {
  final WritingCoachPanelHost _host;

  WritingCoachDiagnosisRunner(this._host);

  WidgetRef get _ref => _host.ref;

  String get _chapterId => _host.chapterId;

  /// ADR-0006 + T-20261025-06 件2：一次读取同时产出结构画像与真实位次（失败/降级 ⇒ null）。
  Future<({String? profile, ({int order, int total})? position})?>
  _buildProfileFacts() async {
    final db = _ref.read(appDatabaseProvider);
    final chapterRepo = ChapterRepository(db);
    final chapter = await chapterRepo.getChapter(_chapterId);
    if (chapter == null) return null;
    return (
      profile: await buildStoryStructureProfileText(
        eventFactRepo: EventFactRepository(db),
        chapterRepo: chapterRepo,
        diagnosisRepo: DiagnosisRepository(db),
        manuscriptId: chapter.manuscriptId,
      ),
      position: await resolveChapterPosition(chapterRepo, chapter),
    );
  }

  /// 诊断链路编排：共用取消令牌（ADR-C87，全链路）+ 分块/单次路由 + 取消/错误处理。
  Future<void> runChain({
    required String sid,
    required String content,
    required String title,
    required String diagPrompt,
    required bool isSelection,
  }) async {
    final cancelToken = CancelToken();
    _host.cancelToken = cancelToken;
    try {
      await _runProgressiveOrSend(
        sid: sid,
        content: content,
        title: title,
        diagPrompt: diagPrompt,
        cancelToken: cancelToken,
      );
    } on ProgressiveMergeOverBudget catch (e) {
      // W-15-B B1：merge 预算拒发——显式提示（设计稿 §3.1「UI 显式报」），不落通用 catch。
      handleError(e.userMessage);
    } on ProgressiveDiagnosisFailed catch (e) {
      // 批 B：分片全失败 / 短章零笔记 ⇒ 明确提示（文案不甩锅给学员）。
      handleError(e.userMessage);
    } on ProgressiveDiagnosisCancelled {
      // 用户主动停止分块诊断：优雅复位（不标记失败、不弹红错）
      handleCancelled();
    } catch (e) {
      handleError(e.toString());
    } finally {
      _host.cancelToken = null;
    }
  }

  /// 分块/单次链路共用的写入目标（store + chatService + 症候启用集下传）。
  ({ChatStore store, ChatService chatService}) _prepareTargets(
    DiagnosisPrefs? diagPrefs,
  ) {
    final store = _ref.read(writingCoachStoreProvider(_chapterId).notifier);
    final chatService = _ref.read(chatServiceProvider)
      ..disabledSyndromeIds = diagPrefs?.effectiveDisabledIds ?? const {};
    return (store: store, chatService: chatService);
  }

  /// 长度路由执行：先分块链路（长文本），null（≤THRESHOLD）则单次 sendMessage。
  ///
  /// 验证层装配点被接线判据（V-1/B4-2）钉在本文件，故 `productionVerificationGate()`
  /// 必须留在父类；温度档/流式增量/进度标签等纯步骤外提至 runner_progressive_steps。
  Future<void> _runProgressiveOrSend({
    required String sid,
    required String content,
    required String title,
    required String diagPrompt,
    required CancelToken cancelToken,
  }) async {
    final diagPrefs = await AppStateRepository(
      _ref.read(appDatabaseProvider),
    ).getDiagnosisPrefs();
    final facts = await _buildProfileFacts();
    // S3 接线（R-027 已批）：configured=三键齐轮次快照；发现层产物每轮恰广播 1 次。
    final configured = await discoveryConfigured();
    DiscoveryParseResult? discoveryResult;
    final progressive = await runProgressiveDiagnosis(
      content: content,
      title: title,
      llmClient: _ref.read(llmClientProvider),
      sessionId: sid,
      teachingMode: _host.teachingMode,
      structureProfile: facts?.profile ?? '',
      disabledSyndromeIds: diagPrefs?.effectiveDisabledIds ?? const {},
      chapterOrder: facts?.position?.order,
      totalChapters: facts?.position?.total,
      mergeTemperature: await mergeTemperature(_ref),
      onContent: (delta) => appendStreamingDelta(_ref, _chapterId, delta),
      cancelToken: cancelToken,
      // 验证层（ADR-0014）：只接本条链（chat 链 `:179` 不动）；三键缺省即禁用。
      verificationGate: productionVerificationGate(),
      onDiscovery: (r) => discoveryResult = r,
      onProgress: (p, c, n) => stageLabel(_host, p, c, n),
    );

    await _dispatchAfterProgressive(
      sid: sid,
      content: content,
      diagPrompt: diagPrompt,
      diagPrefs: diagPrefs,
      configured: configured,
      progressive: progressive,
      discovery: discoveryResult,
      cancelToken: cancelToken,
    );
  }

  /// 分块结果落库 / 否则单次 sendMessage 的路由派发（读宿主状态，保留在父类）。
  Future<void> _dispatchAfterProgressive({
    required String sid,
    required String content,
    required String diagPrompt,
    required DiagnosisPrefs? diagPrefs,
    required bool configured,
    required ProgressiveResult? progressive,
    required DiscoveryParseResult? discovery,
    required CancelToken cancelToken,
  }) async {
    final targets = _prepareTargets(diagPrefs);
    if (progressive != null) {
      await _commitProgressive(
        sid,
        progressive,
        content,
        targets.chatService,
        discoverySectionOf(configured, discovery),
      );
      // T-20261220-03：诊断落库成功后才触发摘要（不 await、不阻塞）
      _kickRecapGeneration();
      await handleComplete(sid);
      return;
    }

    await _runSingleSend(
      sid: sid,
      diagPrompt: diagPrompt,
      fullText: content,
      store: targets.store,
      chatService: targets.chatService,
      cancelToken: cancelToken,
    );
  }

  /// T-20261220-03：诊断落库成功后**异步**生成本章摘要。
  ///
  /// 边界全在这一个函数里：
  ///   · 只触发、不 await ⇒ 摘要慢了不影响诊断完成回调与 UI；
  ///   · 失败不写摘要 key（`ChapterRecapWiring` 内部 catch + 留痕），这里再兜一层；
  ///   · **不做 backfill**：只喂当前章节 id，没有「遍历全书」的形状；
  ///   · 单章恰好 1 次调用：正文 >4000 字在 wiring 里直接 skip（不拆块）。
  void _kickRecapGeneration() {
    final db = _ref.read(appDatabaseProvider);
    final llm = _ref.read(llmClientProvider);
    final wiring = ChapterRecapWiring(
      appState: AppStateRepository(db),
      chapterRepo: ChapterRepository(db),
      completer: (messages, {int? maxTokens}) =>
          llm.chatCompletion(messages, maxTokens: maxTokens),
    );
    unawaited(
      wiring.generateForChapter(_chapterId).catchError((Object e) {
        debugPrint('[recap] 触发失败（不影响诊断、不写 key）：$e');
        return RecapOutcome.failed;
      }),
    );
  }

  /// 分块链路结果落库（解析 + 持久化 + 卡片插入）。
  Future<void> _commitProgressive(
    String sid,
    ProgressiveResult progressive,
    String content,
    ChatService chatService,
    DiscoverySectionCard? discovery,
  ) async {
    await chatService.commitDiagnosisFromContent(
      sessionId: sid,
      fullContent: progressive.fullContent,
      chapterContent: content,
      // S3：出口三折叠条数据随诊断卡落库（null ⇒ 不落 key ⇒ S0）。
      discovery: discovery,
      chunkBreakdown: progressive.breakdown,
    );
  }

  /// 单次诊断 sendMessage（D1 链路）。
  Future<void> _runSingleSend({
    required String sid,
    required String diagPrompt,
    required String fullText,
    required ChatStore store,
    required dynamic chatService,
    required CancelToken cancelToken,
  }) async {
    await chatService.sendMessage(
      sid,
      diagPrompt,
      SendMessageCallbacks(
        onStream: store.appendStreamingContent,
        onComplete: (_, _) => _onDiagnosisComplete(sid),
        onErrorWithReason: (error, reason) =>
            _recordFailureWithReason(sid, store, error, reason),
        onDiagnosisFailureMarked: (reason) =>
            store.markLastUserMessageFailed(reason: reason),
        onCancelled: handleCancelled,
      ),
      SendMessageOptions(
        phase: TeachingPhase.p1World,
        attitude: _host.attitude,
        teachingMode: _host.teachingMode,
        // 批次64（B62g）：透传编辑器活动时间戳，心流判定叠加编辑活跃
        lastEditorEditAtSec: _ref.read(editorActivityProvider),
        // ADR-C87：取消令牌——诊断中可主动中止
        cancelToken: cancelToken,
        // 批次98：诊断全文运行时注入（不落库，对话历史只展示简洁消息）
        chapterFullText: fullText,
      ),
    );
  }

  /// 单次链完成：先走既有完成回调（刷新消息/复位），再异步触发摘要。
  ///
  /// ★ 顺序有依赖：摘要读的是**已落库**的正文与 hash，必须在诊断落库之后触发。
  /// ★ 短章（≤4000 字）走的就是这条单次链 —— 如果只钩分块链，摘要将**永远不生成**
  ///   （分块链恰好是 >4000 字那条，wiring 会 skip）。两条链都要钩。
  Future<void> _onDiagnosisComplete(String sid) async {
    await handleComplete(sid);
    _kickRecapGeneration();
  }

  /// 诊断完成：刷新消息 + 复位流式/诊断中 + 完成反馈 + 会话收口卡（T-20261018-02）。
  Future<void> handleComplete(String sid) async {
    final sessionRepo = SessionRepository(_ref.read(appDatabaseProvider));
    final messages = await sessionRepo.listMessages(sid);
    final store = _ref.read(writingCoachStoreProvider(_chapterId).notifier);
    store.setMessages(messages);
    store.setStreaming(false);
    if (_host.isMounted) {
      _host.isDiagnosing = false;
      _host.streamStageLabel = null;
      // ignore: use_build_context_synchronously
      showDiagnosisCompleteSnack(_host.context);
    }
    // T-20261018-02（A 议题）：会话收口卡——三条件全不满足不出卡、失败静默；插入后刷新一次消息使收口卡即时出现（重开会话亦经消息持久化恢复）。
    await _emitSessionHarvest(sid);
    if (_host.isMounted) {
      final refreshed = await sessionRepo.listMessages(sid);
      _ref
          .read(writingCoachStoreProvider(_chapterId).notifier)
          .setMessages(refreshed);
    }
    markGrowthDirty(_ref); // T-20261201-02 D1-c：诊断已落库 ⇒ 置脏（两条链汇聚此处）
  }

  /// 装配并插入会话收口卡（T-20261018-02）：症候集/焦点从落库行直读，assembler 内部自判触发条件。
  Future<void> _emitSessionHarvest(String sid) async {
    try {
      final db = _ref.read(appDatabaseProvider);
      final diagRepo = DiagnosisRepository(db);
      final latest = await diagRepo.getLatestDiagnosis(sid);
      if (latest == null) return;
      final trainingRepo = TrainingResultRepository(db);
      final chapterRepo = ChapterRepository(db);
      final appStateRepo = AppStateRepository(db);
      final editDiffRepo = EditDiffEventRepository(db);
      final sessionRepo = SessionRepository(db);
      final assembler = SessionHarvestAssembler(
        diagRepo: diagRepo,
        trainingRepo: trainingRepo,
        completionQuerier: ChapterCompletionQuerier(
          editDiffRepo,
          appStateRepo,
          chapterRepo,
        ),
        sessionRepo: sessionRepo,
      );
      final syndromes = syndromePairsOf(latest.syndromes);
      await assembler.assembleAndInsert(
        sessionId: sid,
        currentSyndromes: syndromes,
        nextFocusId: latest.currentTeachingFocusId,
      );
    } catch (e) {
      // 收口卡失败不阻断诊断完成主流程（对齐候选区失败静默先例）。
      debugPrint('[DiagnosisRunner] 收口卡装配失败(不阻断): $e');
    }
  }

  /// 诊断链发送失败（T-20261224-11）：分型登记 + 失败卡 + 留痕，复用对话面同一套
  /// 共用登记逻辑；同时保留既有失败复位职责（清流式态 / 复位阶段标签）。
  ///
  /// 既有诊断面失败出口是错误横幅（`setError`）：这里保留横幅并把原因码一并挂上，
  /// 供错误条 / 气泡按码出分型短语；失败卡与留痕走共用 helper。
  void _recordFailureWithReason(
    String sid,
    ChatStore store,
    String error,
    String reason,
  ) {
    if (_host.isMounted) {
      _host.isDiagnosing = false;
      _host.streamStageLabel = null;
    }
    store.setError(error, reason: reason);
    recordSendFailureWithReason(
      sessionRepo: SessionRepository(_ref.read(appDatabaseProvider)),
      sessionId: sid,
      reason: reason,
      replaceMessages: store.setMessages,
      addMessage: store.addMessage,
      markLastUserMessageFailed: (reason) =>
          store.markLastUserMessageFailed(reason: reason),
    );
  }

  /// 诊断错误：复位诊断中标志 + 写入 store 错误。
  void handleError(String error) {
    if (_host.isMounted) {
      _host.isDiagnosing = false;
      _host.streamStageLabel = null;
    }
    _ref.read(writingCoachStoreProvider(_chapterId).notifier).setError(error);
  }

  /// 用户主动停止诊断：优雅复位（不标记失败、不弹红错）。
  void handleCancelled() {
    _ref.read(writingCoachStoreProvider(_chapterId).notifier).cancelStreaming();
    if (_host.isMounted) {
      _host.isDiagnosing = false;
      _host.streamStageLabel = null;
    }
  }
}
