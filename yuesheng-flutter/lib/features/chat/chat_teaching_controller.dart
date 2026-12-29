// chat_teaching_controller — 聊天页发送/训练动作控制器
// 从 chat_teaching.dart（原 part/extension）真分解而来（满足 R-019）：handleSend /
// cancelGeneration / submitPractice / buildEvaluationReportForLastMessage / handleTeachPrinciple；
// 依赖经 [ChatPageHost] 显式注入，取消令牌本控制器私有持有（原 174 行 _handleSend 已拆）。

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../data/repositories/student_model_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/capability_providers.dart';
import '../../providers/chat_attachment_provider.dart';
import '../../providers/chat_store.dart';
import '../../providers/evaluation_providers.dart';
import '../../providers/growth_dirty_signal.dart';
import '../../providers/practice_providers.dart';
import '../../providers/range_diagnosis_providers.dart';
import '../../providers/session_providers.dart';
import '../../services/chat_message_types.dart';
import '../../services/diagnosis_failure_tracker.dart';
import '../../services/diagnosis_read_prefetch.dart';
import '../../services/send_precheck.dart';
import '../../widgets/yue_sheet.dart' show showYueModalBottomSheet;
import '../growth/diagnosis_picker_sheet.dart';
import '../../types/teaching_types.dart';
import '../onboarding/api_config_nudge.dart';
import 'chat_mention_resolver.dart';
import 'chat_page_host.dart';
import 'chat_range_diagnosis_controller.dart';
import 'tier_correction_confirm.dart';
import '../writing/writing_coach_panel_interactions.dart';

/// 聊天页发送与训练动作
class ChatTeachingController {
  final ChatPageHost host;

  /// @ 引用解析（解析 / 落库 / 快照 / 反馈）
  late final ChatMentionResolver _mentions = ChatMentionResolver(host);

  /// 当前进行中的流式请求取消令牌；非 null 表示正在生成，可用于「停止生成」。
  CancelToken? _cancelToken;

  /// 流式「代际」号：每发起一次发送自增。A4 会话守卫只防「跨会话」旧流，不防
  /// 「同会话内」上一轮流的迟到 chunk/缓冲——暂停后用户紧接着提交反馈时，旧 run
  /// 的 onStream 仍会往共享 streamingContent 上拼，新旧输出混进同一气泡。代际号让
  /// 旧 run 的回调在新 run 开始后全部失效（与 A4 isCurrentSession 同模式）。
  int _generation = 0;

  late final ChatRangeDiagnosisController _range = ChatRangeDiagnosisController(
    host,
  );

  ChatTeachingController(this.host) {
    // 「诊断」这类整句命令先过范围诊断分流：谁拥有这条发送漏斗，谁负责分流。
    // 放在构造里而不是 chat 页 initState——`chat_page.dart` 已顶到 R-019 行数线，
    // 再加装配行会撞线，而分流本身是漏斗的职责而非页面状态。
    rangeDiagnosisTaker = _range.tryStart;
  }

  /// 范围诊断分流（chat 页装配；null = 不启用）。
  ///
  /// 放在这里而不是 UI 的 `onSendOverride`：那条路一改会把快问快答通道和新手模式
  /// 一起关掉。`handleSend` 是所有发送的唯一漏斗，挂这里最省事也最少副作用。
  /// 返回 true = 这句话已由范围诊断接管，别再发普通消息。
  Future<bool> Function(MentionOutcome mention)? rangeDiagnosisTaker;

  /// 进入 / 切换会话时对齐范围诊断状态（见 [ChatRangeDiagnosisController.restoreForSession]）。
  Future<void> restoreRangeDiagnosisFor(String sessionId) =>
      _range.restoreForSession(sessionId);

  /// 发送消息（含 @ 引用解析、流式回调装配、取消令牌生命周期）。
  Future<void> handleSend(
    String text, {
    TeachingSubphase? subphase,
    void Function(TrainingResult)? onTrainingResult,
    String? stageLabel, // 批次49：流式阶段标签
    String? chapterFullText, // 批次98：诊断全文运行时注入，不落库
    ({int order, int total})? chapterPosition, // W-45：真实位次/总章数，null 不注入
    String? trainingSyndromeId,
    TrainingSelfAssessment? trainingSelfAssessment,
  }) async {
    if (text.isEmpty) return;
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    final mention = await _mentions.resolve(text, bootstrap.sessionId);
    final store = host.ref.read(chatStoreProvider.notifier);
    // 「先聊聊」一次性旁路：按纯聊天直发，跳过 precheck 守门与范围分流。
    final plain = store.consumePlainChatOnce();
    // 发送前可执行性判定（本地纯函数，零模型零 API）：只引用没说话 ⇒ 不发请求、
    // 不落诊断、user 消息不入库；输入框原文保留，消息区就地出三按钮。
    final precheck = plain
        ? null
        : evaluate(rawText: text, refs: mention.mentions);
    if (!plain && precheck!.refOnly) {
      // 引用已在 resolve 阶段落库（无主首条自动设主）：反馈照出，保留既有
      // 「已引用」绑定提示；被拦的只是发消息/诊断，不把引用绑定反馈一并跳过。
      _mentions.showFeedback(mention);
      store.showRefOnlyPrompt(precheck);
      return;
    }
    if (mention.text.trim().isEmpty) return;
    // 判命令要用**去 @ 之后**的文本（原始句含 `@《书名》` 永不算命中）；
    // 此处 @ 已落成主引用，下游才拿得到 manuscriptId。
    final taker = rangeDiagnosisTaker;
    if (!plain && taker != null && await taker(mention)) return;
    await _dispatchSend(
      bootstrap.sessionId,
      mention,
      rawText: text,
      subphase: subphase,
      onTrainingResult: onTrainingResult,
      stageLabel: stageLabel,
      chapterFullText: chapterFullText,
      chapterPosition: chapterPosition,
      trainingSyndromeId: trainingSyndromeId,
      trainingSelfAssessment: trainingSelfAssessment,
    );
  }

  /// 守门通过后的发消息主体：API nudge → 引用反馈/起手 UI → 流式请求装配。
  Future<void> _dispatchSend(
    String sessionId,
    MentionOutcome mention, {
    String? rawText,
    TeachingSubphase? subphase,
    void Function(TrainingResult)? onTrainingResult,
    String? stageLabel,
    String? chapterFullText,
    ({int order, int total})? chapterPosition,
    String? trainingSyndromeId,
    TrainingSelfAssessment? trainingSelfAssessment,
  }) async {
    await _maybeShowApiNudge(rawText ?? mention.text);
    _mentions.showFeedback(mention);
    _beginSendUi(stageLabel);

    final chatService = host.ref.read(chatServiceProvider);
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    // 代际号 +1：本轮的回调只认这个号；暂停/新发送都会让旧 run 回调失效。
    final gen = ++_generation;
    try {
      await chatService.sendMessage(
        sessionId,
        mention.text,
        _buildCallbacks(sessionId, onTrainingResult, gen),
        _buildOptions(
          cancelToken,
          chapterFullText,
          mention.referencesJson,
          chapterPosition,
          trainingSyndromeId,
          trainingSelfAssessment,
        ),
        subphase: subphase,
      );
    } catch (e) {
      host.ref.read(chatStoreProvider.notifier).setError(e.toString());
    } finally {
      // 无论完成/失败/取消，令牌都一次性作废，下次发送新建
      _cancelToken = null;
    }
  }

  /// C2 引导（R-019 自 [handleSend] 拆出）：首次真实请求且未配 API ⇒ 弹一次性引导。
  Future<void> _maybeShowApiNudge(String text) async {
    await maybeConfirmTierCorrection(
      context: host.context,
      ref: host.ref,
      text: text,
    );
    if (!host.context.mounted) return;
    return maybeShowApiConfigNudge(
      host.context,
      host.ref.read(appDatabaseProvider),
    );
  }

  /// 发送前的 UI 切换（R-019 自 [handleSend] 拆出）：置流式标志 + 清空输入栏。
  /// - `setStreaming(true, stageLabel:)`：输入栏进入发送中态并显示阶段标签。
  /// - 清空输入栏（ADR-C84）：消息已发出，输入栏立即可编辑下一条；`mounted` 守卫防卸载后调用。
  void _beginSendUi(String? stageLabel) {
    host.ref
        .read(chatStoreProvider.notifier)
        .setStreaming(true, stageLabel: stageLabel);
    // 新一轮普通消息发出时收起上一轮范围诊断的底部摘要条（详情已在消息流里）。
    host.ref.read(rangeDiagnosisProgressProvider.notifier).state = null;
    host.ref.read(rangeDiagnosisNoticeProvider.notifier).state = null;
    if (host.mounted) host.setInputText('');
  }

  /// 装配流式回调（落库上屏 / 流式增量 / 完成复位 / 取消 / Teacher 两段式）。
  SendMessageCallbacks _buildCallbacks(
    String sessionId,
    void Function(TrainingResult)? onTrainingResult,
    int gen,
  ) {
    // A4：闭包捕获的 sessionId 必须仍是当前激活会话，否则旧会话 chunk/完成/错误一律丢弃。
    bool isCurrentSession() => _isActiveSession(sessionId);
    // 代际守卫：同会话内上一轮（已暂停/已完结）run 的迟到回调一律丢弃（暂停混流修复）。
    bool isCurrentGeneration() => _generation == gen;

    return SendMessageCallbacks(
      // ADR-C84：用户消息落库即上屏（流式中断/失败也保证消息可见）
      onUserMessagePersisted: (message) {
        if (!isCurrentGeneration()) return;
        host.ref.read(chatStoreProvider.notifier).addMessage(message);
      },
      onStream: (delta) {
        if (!isCurrentSession() || !isCurrentGeneration()) return;
        host.ref.read(chatStoreProvider.notifier).appendStreamingContent(delta);
      },
      onComplete: (fullContent, messageId) => _onStreamComplete(sessionId, gen),
      // ADR-0010：未见结束标记 —— 只打展示标记，不动已落库内容
      onStreamTruncated: (messageId) {
        if (!isCurrentSession() || !isCurrentGeneration()) return;
        host.ref
            .read(chatStoreProvider.notifier)
            .markMessageTruncated(messageId);
      },
      onErrorWithReason: (_, reason) =>
          _recordSendFailure(sessionId, gen, reason),
      onDiagnosisFailureMarked: (reason) =>
          _markDiagnosisFailure(sessionId, gen, reason),
      onCancelled: () {
        if (!isCurrentGeneration()) return;
        host.ref.read(chatStoreProvider.notifier).cancelStreaming();
      },
      onTeacherPhase: (teacherActive) {
        if (!isCurrentGeneration()) return;
        host.ref
            .read(chatStoreProvider.notifier)
            .updateStreamingStageLabel(teacherActive ? '正在生成教学建议…' : null);
      },
      onTeacherCancelled: _showTeacherCancelledSnack,
      // T-20261201-02 D1-c：训练已落库 ⇒ 先置脏再转交（覆盖 submitPractice / handleSend 两条入口）。
      onTrainingResult: growthDirtyTrainingCallback(host.ref, onTrainingResult),
    );
  }

  void _recordSendFailure(String sessionId, int gen, String reason) {
    if (!_isActiveSession(sessionId) || _generation != gen) return;
    final store = host.ref.read(chatStoreProvider.notifier);
    store.markLastUserMessageFailed(reason: reason);
    recordSendFailureCard(
      sessionRepo: SessionRepository(host.ref.read(appDatabaseProvider)),
      sessionId: sessionId,
      reason: reason,
      replaceMessages: store.setMessages,
      addMessage: store.addMessage,
    );
  }

  /// T-20261224-18：截断失败卡已由跟踪器落库，这里只补「最后 user 行标失败」，
  /// 供卡上重试（retryLastFailed）回指；不重复插卡 / 不弹错误条。
  void _markDiagnosisFailure(String sessionId, int gen, String reason) {
    if (!_isActiveSession(sessionId) || _generation != gen) return;
    host.ref
        .read(chatStoreProvider.notifier)
        .markLastUserMessageFailed(reason: reason);
  }

  bool _isActiveSession(String sessionId) =>
      host.ref.read(sessionBootstrapProvider).valueOrNull?.sessionId ==
      sessionId;

  /// 流式完成：回读消息展示落库诊断卡；仅当仍是当前 run 才复位流式并触发态度检查。
  Future<void> _onStreamComplete(String sessionId, int gen) async {
    bool stillHere() => _isActiveSession(sessionId);
    if (!stillHere()) return;
    final isCurrentGen = _generation == gen;
    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));
    final messages = await sessionRepo.listMessages(sessionId);
    if (!stillHere()) return;
    host.ref.read(chatStoreProvider.notifier).setMessages(messages);
    if (isCurrentGen) {
      host.ref.read(chatStoreProvider.notifier).setStreaming(false);
      host.scheduleAttitudeCheck();
    }
  }

  /// Teacher 建议被用户暂停：轻提示解释「暂停后仍出现症候卡」。
  void _showTeacherCancelledSnack() {
    if (!host.mounted) return;
    ScaffoldMessenger.of(
      host.context,
    ).showSnackBar(const SnackBar(content: Text('诊断已完成，教学建议已停止')));
  }

  /// 装配发送选项（阶段/态度/全文注入/心流信号/引用快照/取消令牌/图片附件）。
  SendMessageOptions _buildOptions(
    CancelToken cancelToken,
    String? chapterFullText,
    String? referencesJson,
    ({int order, int total})? chapterPosition,
    String? trainingSyndromeId,
    TrainingSelfAssessment? trainingSelfAssessment,
  ) {
    final attachmentBlocks = host.ref
        .read(pendingAttachmentsProvider.notifier)
        .drain(); // C147：发送前取走待发图片附件
    return SendMessageOptions(
      phase: TeachingPhase.p0Engage,
      attitude: host.attitude,
      teachingMode: host.teachingMode,
      chapterFullText: chapterFullText, // 批次98：全文运行时注入
      lastEditorEditAtSec: host.ref.read(editorActivityProvider), // 批次7 O1
      referencesJson: referencesJson, // 批次71：@ 引用快照
      attachmentBlocks: attachmentBlocks, // C147：图片附件
      chapterOrder: chapterPosition?.order, // W-45：真实位次，null 不注入
      totalChapters: chapterPosition?.total,
      trainingSyndromeId: trainingSyndromeId,
      trainingSelfAssessment: trainingSelfAssessment,
      cancelToken: cancelToken, // 取消令牌：让用户在生成中可主动中止
    );
  }

  /// 主动停止当前生成（「停止生成」按钮回调）。
  ///
  /// 除取消 HTTP 请求外还要：① 代际号 +1，让本轮在途回调失效（迟到增量不拼进
  /// 下一轮气泡）；② 立即清空 streamingContent，软取消窗口里的旧诊断文本不留到下一轮。
  void cancelGeneration() {
    // 范围诊断跑批在跑时，输入栏右侧红色停止键也应能叫停范围（当前章跑完即停）。
    host.ref.read(rangeDiagnosisStopProvider.notifier).state = true;
    _generation++;
    _cancelToken?.cancel('用户取消生成');
    host.ref.read(chatStoreProvider.notifier).cancelStreaming();
  }

  /// T3 训练系统：提交练习作答（复用 handleSend，强制 subphase=FEEDBACK）。
  Future<void> submitPractice(
    String content, [
    TrainingSelfAssessment? assessment,
  ]) async {
    final task = host.ref.read(practiceStoreProvider).activePracticeTask;
    final practiceStore = host.ref.read(practiceStoreProvider.notifier);
    practiceStore.setSubmitting(true);
    try {
      await handleSend(
        content,
        subphase: TeachingSubphase.feedback,
        trainingSyndromeId: task?.syndromeId,
        trainingSelfAssessment: assessment,
        stageLabel: '正在评估你的改写…', // 批次49：训练评估打标
        // D1′：体内须真 await（不变量见 growth_dirty_signal.dart 头注释）。
        onTrainingResult: (result) async {
          practiceStore.setTrainingResult(result);
          await Future.wait([
            buildEvaluationReportForLastMessage(),
            // TR 自评已随本轮结果一次性落库；这里仅补 FSRS 消费的 TH rating。
            if (assessment != null)
              _persistSelfAssessment(task?.syndromeId, assessment),
          ]);
        },
      );
    } finally {
      practiceStore.setSubmitting(false);
      practiceStore.submitPractice();
    }
  }

  /// 训练轮结果已带自评落库；此处仅补 teaching_history 的回忆难度。
  Future<void> _persistSelfAssessment(
    String? syndromeId,
    TrainingSelfAssessment assessment,
  ) async {
    try {
      final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
      if (bootstrap == null || syndromeId == null) return;
      // FSRS 消费 TH 副本；无 rating 时跳过。
      if (assessment.userRating != null) {
        await StudentModelRepository(
          host.ref.read(appDatabaseProvider),
        ).updateLatestTrainingRating(
          bootstrap.sessionId,
          rating: assessment.userRating!,
          syndromeId: syndromeId,
        );
      }
    } catch (e, s) {
      debugPrint('[SelfAssessment] 回写失败: $e $s');
    }
  }

  /// T4 评估报告：训练反馈落库后，为最后一条 assistant 消息构建评估报告。
  Future<void> buildEvaluationReportForLastMessage() async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));
    final messages = await sessionRepo.listMessages(bootstrap.sessionId);
    final lastAssistant = messages
        .where((m) => m.role == 'assistant')
        .lastOrNull;
    if (lastAssistant != null) {
      await host.ref
          .read(evaluationReportsProvider.notifier)
          .buildEvaluationReport(bootstrap.sessionId, lastAssistant.id);
    }
  }

  /// 批次61：Teacher 建议卡「教我原理」→ 发送原理讲解请求。
  /// 文案真源：writing_coach_panel_interactions.buildTeachPrincipleMessage
  /// （原本文件手抄同文「我想了解「X」的原理。…一次只讲一个点。」已删除）。
  void handleTeachPrinciple(String syndromeName) {
    if (host.ref.read(chatStoreProvider).isStreaming) return;
    host.setInputText('');
    handleSend(buildTeachPrincipleMessage(syndromeName));
    host.scheduleAttitudeCheck();
  }

  /// 三按钮「整本诊断」：按当前会话主引用直接起一轮范围诊断。
  Future<void> handleRefOnlyStartRangeDiagnosis() async {
    host.ref.read(chatStoreProvider.notifier).clearRefOnlyPrompt();
    await _range.startDiagnosis();
  }

  /// 三按钮「只看某章」：弹章节选择器，选章后走自动诊断（等价 `@该章 诊断`）。
  Future<void> handleRefOnlyPickChapter() async {
    if (!host.mounted) return;
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    final db = host.ref.read(appDatabaseProvider);
    final target = await boundChapterTargetFor(
      sessionRepo: SessionRepository(db),
      chapterRepo: ChapterRepository(db),
      referenceRepo: host.ref.read(referenceCapabilityProvider),
      sessionId: bootstrap.sessionId,
    );
    final manuscriptId = target.manuscriptId;
    final context = host.context;
    if (!context.mounted || manuscriptId == null || manuscriptId.isEmpty) {
      return;
    }
    await showYueModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => DiagnosisPickerSheet(
        onlyManuscriptId: manuscriptId,
        onSelect: (_, chapter) {
          host.ref.read(pendingDiagnosisChapterProvider.notifier).state =
              chapter.id;
          host.ref.read(chatStoreProvider.notifier).clearRefOnlyPrompt();
        },
      ),
    );
  }

  /// 三按钮「先聊聊」：原文按纯聊天直发一次（不注入诊断协议、不落诊断行）。
  void handleRefOnlyChatPlain(String rawText) {
    final store = host.ref.read(chatStoreProvider.notifier);
    store.clearRefOnlyPrompt();
    store.markPlainChatOnce();
    handleSend(rawText);
  }
}
