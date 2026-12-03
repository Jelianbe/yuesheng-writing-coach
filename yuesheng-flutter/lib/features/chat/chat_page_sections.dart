// ─────────────────────────────────────────────────────────────
// chat_page_sections — 聊天页消息列表 / 错误条 / 输入栏分区组件
//
// 从 chat_page.dart 的 192 行 `_buildBody`（形态 b：页面骨架过长）真分解
// 而来：纯渲染 + 回调装配，State 私有方法均经控制器公有 API 传入。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_theme.dart';
import '../../providers/chat_store.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../providers/evaluation_providers.dart';
import '../../providers/fact_batch_providers.dart';
import '../../providers/practice_providers.dart';
import '../../router/app_routes.dart';
import 'chat_input.dart';
import 'chat_messages_controller.dart';
import 'chat_reference_controller.dart';
import 'chat_self_practice.dart';
import 'chat_teaching_controller.dart';
import 'chat_welcome.dart';
import 'message_list.dart';
import '../../theme/app_typography.dart';
import '../../config/app_palette.dart';
import '../../config/svc_copy.dart';

/// 消息列表分区（含练习卡 / 评估报告 / 空态欢迎）
class ChatMessageSection extends ConsumerWidget {
  final ChatState chatState;
  final PracticeState practiceState;
  final EvaluationReportsState evaluationState;
  final Map<String, FactBatchRecord> factBatches;
  final ChatTeachingController teaching;
  final ChatReferenceController reference;
  final ChatMessagesController messages;

  /// P1-6：活跃问题（自主练习的候选症候，反向漏斗）
  final List<ActiveProblemView> activeProblems;

  /// ADR-C122：纯新手模式注入后强制滚动到底（单帧消费）
  final bool forceScrollToBottom;

  const ChatMessageSection({
    super.key,
    required this.chatState,
    required this.practiceState,
    required this.evaluationState,
    required this.factBatches,
    required this.teaching,
    required this.reference,
    required this.messages,
    required this.activeProblems,
    this.forceScrollToBottom = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MessageList(
      messages: chatState.messages,
      isStreaming: chatState.isStreaming,
      streamingContent: chatState.streamingContent,
      streamStageLabel: chatState.streamStageLabel,
      failedMessageIds: chatState.failedMessageIds,
      truncatedMessageIds: chatState.truncatedMessageIds,
      forceScrollToBottom: forceScrollToBottom,
      onRetry: messages.handleRetry,
      onDelete: messages.handleDelete,
      activePracticeTask: practiceState.activePracticeTask,
      trainingResult: practiceState.trainingResult,
      isPracticeSubmitting: practiceState.isSubmitting,
      onSubmitPractice: teaching.submitPractice,
      onSkipPractice: reference.handleSkipPractice,
      onDismissResult: () =>
          ref.read(practiceStoreProvider.notifier).setTrainingResult(null),
      onRetryPractice: () =>
          ref.read(practiceStoreProvider.notifier).retryPractice(),
      evaluationReports: evaluationState.reports,
      // C78 批次3（FR-10）：批次沉淀提示卡数据（内存态，重启即失）
      factBatches: factBatches,
      onDismissEvaluationReport: (messageId) => ref
          .read(evaluationReportsProvider.notifier)
          .dismissEvaluationReport(messageId),
      // E1-b②：评估报告「查看成长记录」→ 成长详情页
      onOpenGrowth: messages.handleOpenGrowth,
      onSaveToFile: reference.handleSaveToFile,
      // 批次61：Teacher 建议卡「教我原理」→ 发消息请求讲解
      onTeachPrinciple: teaching.handleTeachPrinciple,
      // 批次81：三卡回调接线（H1-H3）
      onContinueTraining: messages.handleContinueTraining,
      onViewProfile: messages.handleViewProfile,
      onBackToChat: messages.handleFocusChatInput,
      onAddContent: messages.handleFocusChatInput,
      onContinueChat: messages.handleFocusChatInput,
      onPartialAgreementSubmit: messages.handlePartialAgreementSubmit,
      onPartialAgreementSkip: messages.handlePartialAgreementSkip,
      // 空态 → 欢迎态（对齐 RN messages.length===0 → ChatWelcome）
      emptyWidget: _buildEmptyWidget(context, ref),
    );
  }

  /// 空态欢迎（ADR-C122：卡片墙退役后，仅保留去书架 + 自主练习）。
  Widget _buildEmptyWidget(BuildContext context, WidgetRef ref) {
    return Center(
      child: ChatWelcome(
        onStartWriting: () => context.go(AppRoutes.bookshelf),
        // P1-6：自主练习入口（自选症候 × 类型 × 难度）——#5 起唯一实现在
        // chat_self_practice.dart（与活跃问题面板页脚共享，不双 copy）
        // ★ 2026-12-02（T-20261202-06）：空候选时不给回调。
        //   本页只在「无历史消息」时渲染 ⇒ activeProblems 必为空
        //   （listActiveProblems 按 sessionId 查，新会话 0 行）。
        //   原实现恒传闭包 ⇒ chat_welcome.dart:77 的 `!= null` 恒真，
        //   按钮照常可点，但弹层拿不到候选、syndromeId 为 null，
        //   提交后 TH/TR/埋点全不写（用户看到结果、系统零记录）。
        //   与 task_panel.dart:65 的空态守卫对齐：无候选 ⇒ 不渲染按钮。
        onSelfPractice: activeProblems.isEmpty
            ? null
            : () => openSelfPracticeSheet(context, ref, activeProblems),
      ),
    );
  }
}

/// bootstrap 失败态（P2-7：release 构建中不向用户展示 stack trace 技术细节）
///
/// ST-1（T-20261111-01，舰长 2026-11-11 批）：**补「下一步」**。
/// 此前只有「初始化失败，请重试」一句文案却**没有任何可点控件** —— 文案
/// 承诺了一个不存在的动作，用户被卡死在死状态（仓库自己在
/// `test/providers/session_providers_test.dart:210` 注释里写明「无重试入口」）。
/// 按钮标签**逐字复用库内既有字符串**「重试」（`bookshelf_error_view.dart:47`
/// 同串），不新造措辞 ⇒ 不触 R-027。
class ChatBootstrapErrorView extends StatelessWidget {
  final Object error;

  /// 重试回调（重新触发 `sessionBootstrapProvider`）。null ⇒ 不渲染按钮。
  final VoidCallback? onRetry;

  const ChatBootstrapErrorView({super.key, required this.error, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final retry = onRetry;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.error_outline, size: 32, color: context.palette.danger),
          const SizedBox(height: 8),
          Text('初始化失败，请重试', style: context.text.body),
          if (retry != null) ...[
            const SizedBox(height: AppSpacing.md),
            TextButton(
              onPressed: retry,
              style: TextButton.styleFrom(
                foregroundColor: context.palette.primary,
                minimumSize: const Size(88, 48),
              ),
              child: const Text('重试'),
            ),
          ],
          const SizedBox(height: 4),
          if (kDebugMode)
            Text(
              '$error',
              style: TextStyle(
                fontSize: 12,
                color: context.palette.textTertiary,
              ),
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }
}

/// 发送失败错误条（release 静默：不展示异常技术细节，对齐 P2-7 铁律）
class ChatErrorBar extends ConsumerWidget {
  final ChatState chatState;

  const ChatErrorBar({super.key, required this.chatState});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      color: context.palette.dangerBg,
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              kDebugMode ? chatState.error! : kOperationFailed('发送'),
              style: TextStyle(fontSize: 13, color: context.palette.danger),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: () => ref.read(chatStoreProvider.notifier).clearError(),
          ),
        ],
      ),
    );
  }
}

/// 底部输入栏分区
class ChatComposerSection extends StatelessWidget {
  final String inputText;
  final bool isStreaming;
  final GlobalKey<ChatInputState> chatInputKey;
  final ValueChanged<String> onInputChange;
  final ChatTeachingController teaching;
  final ChatReferenceController reference;

  /// 思考开关（2026-09-15 起位于「+」上方面板内）：
  /// 当前是否开启 + 当前档位展示名 + 切换回调。
  final bool thinkingEnabled;
  final String reasoningTierLabel;
  final ValueChanged<bool> onThinkingToggle;

  /// ADR-C122：➕ 面板「纯新手模式」回调 + novice 期间发送通道
  /// （onSendOverride 非 null 时优先于 teaching.handleSend）。
  final VoidCallback onNoviceMode;
  final ValueChanged<String>? onSendOverride;

  const ChatComposerSection({
    super.key,
    required this.inputText,
    required this.isStreaming,
    required this.chatInputKey,
    required this.onInputChange,
    required this.teaching,
    required this.reference,
    required this.thinkingEnabled,
    required this.reasoningTierLabel,
    required this.onThinkingToggle,
    required this.onNoviceMode,
    this.onSendOverride,
  });

  @override
  Widget build(BuildContext context) {
    return ChatInput(
      key: chatInputKey,
      input: inputText,
      isStreaming: isStreaming,
      onInputChange: onInputChange,
      onSend: onSendOverride ?? teaching.handleSend,
      onStop: teaching.cancelGeneration,
      onUploadFile: reference.handleUploadFile,
      onMention: reference.handleMention,
      onNoviceMode: onNoviceMode,
      thinkingEnabled: thinkingEnabled,
      reasoningTierLabel: reasoningTierLabel,
      onThinkingToggle: onThinkingToggle,
    );
  }
}
