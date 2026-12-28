// ─────────────────────────────────────────────────────────────
// chat_page_body — 聊天页主体视图（头部/任务面板/消息/输入装配）
//
// 从 chat_page.dart 的 192 行 `_buildBody`（形态 b：页面骨架过长）真分解
// 而来：宿主只保留数据装配，渲染树拆为 [ChatPageBody] 及其分区组件。
// 消息/错误条/输入栏分区见 chat_page_sections.dart。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../config/reasoning_tier.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../providers/chat_store.dart';
import '../../providers/evaluation_providers.dart';
import '../../providers/fact_batch_providers.dart';
import '../../providers/practice_providers.dart';
import '../../providers/reasoning_tier_provider.dart';
import '../../services/attitude_advisor.dart';
import '../../types/teaching_types.dart';
import '../app_settings/coach_settings_page.dart';
import 'attitude_suggestion_banner.dart';
import 'chat_attitude_controller.dart';
import 'chat_self_practice.dart';
import 'chat_diagnosis_controller.dart';
import 'chat_header.dart';
import 'chat_input.dart';
import 'chat_messages_controller.dart';
import 'chat_page_sections.dart';
import 'chat_reference_controller.dart';
import 'ref_only_prompt_bar.dart';
import 'chat_session_controller.dart';
import 'chat_teaching_controller.dart';
import 'package:writingcoach/widgets/diagnosis_range_card.dart';
import 'package:writingcoach/providers/range_diagnosis_providers.dart';
import 'encouragement_text.dart';
import 'task_panel.dart';

/// 聊天页主体（bootstrap 就绪后）
class ChatPageBody extends ConsumerWidget {
  final ChatState chatState;
  final AttitudeLevel attitude;

  /// C129：本会话是否锁定自身态度（true → 头部态度区显「本会话已锁定」）
  final bool attitudeLocked;
  final TeachingPhase phase;
  final String? primaryRefTitle;
  final String? activePersonaName;
  final AttitudeSuggestion? attitudeSuggestion;
  final List<ActiveProblemView> activeProblems;
  final bool showTaskPanel;
  final String inputText;
  final GlobalKey<ChatInputState> chatInputKey;
  final ValueChanged<String> onInputChange;
  final VoidCallback onToggleTaskPanel;
  final VoidCallback onOpenSessionDrawer;

  /// ADR-C122：➕ 面板「纯新手模式」回调 + novice 期间发送通道。
  final VoidCallback onNoviceMode;
  final ValueChanged<String>? onSendOverride;

  /// ADR-C122：纯新手模式注入后强制滚动到底（单帧消费）
  final bool forceScrollToBottom;

  final ChatAttitudeController attitudeController;
  final ChatDiagnosisController diagnosis;
  final ChatTeachingController teaching;
  final ChatReferenceController reference;
  final ChatMessagesController messages;
  final ChatSessionController session;

  const ChatPageBody({
    super.key,
    required this.chatState,
    required this.attitude,
    required this.attitudeLocked,
    required this.phase,
    required this.primaryRefTitle,
    required this.activePersonaName,
    required this.attitudeSuggestion,
    required this.activeProblems,
    required this.showTaskPanel,
    required this.inputText,
    required this.chatInputKey,
    required this.onInputChange,
    required this.onToggleTaskPanel,
    required this.onOpenSessionDrawer,
    required this.onNoviceMode,
    this.onSendOverride,
    this.forceScrollToBottom = false,
    required this.attitudeController,
    required this.diagnosis,
    required this.teaching,
    required this.reference,
    required this.messages,
    required this.session,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final practiceState = ref.watch(practiceStoreProvider);
    final evaluationState = ref.watch(evaluationReportsProvider);
    final factBatches = ref.watch(factBatchProvider);
    // 思考档位（UI 侧唯一真源）：输入框开关 + 头部「更多」菜单共用同一
    // provider，写操作经 notifier 落 app_state ⇒ 两处入口天然同步
    final reasoningTier = ref.watch(reasoningTierProvider);
    return Column(
      children: [
        _buildHeader(ref, context, reasoningTier),
        ChatTaskSection(
          chatState: chatState,
          phase: phase,
          showTaskPanel: showTaskPanel,
          activeProblems: activeProblems,
          onToggle: onToggleTaskPanel,
          diagnosis: diagnosis,
          // 交互批 #5：此处是持 ref 的父 build——闭包在这里造，向下传
          onSelfPractice: () =>
              openSelfPracticeSheet(context, ref, activeProblems),
        ),
        Expanded(
          child: ChatMessageSection(
            chatState: chatState,
            practiceState: practiceState,
            evaluationState: evaluationState,
            factBatches: factBatches,
            teaching: teaching,
            reference: reference,
            messages: messages,
            activeProblems: activeProblems,
            forceScrollToBottom: forceScrollToBottom,
            quickPromptChannelEnabled: onSendOverride == null,
          ),
        ),
        if (chatState.refOnlyPrompt != null)
          RefOnlyPromptBar(
            onStartRange: teaching.handleRefOnlyStartRangeDiagnosis,
            onPickChapter: teaching.handleRefOnlyPickChapter,
            onChatPlain: () => teaching.handleRefOnlyChatPlain(
              chatState.refOnlyPrompt!.rawText,
            ),
          ),
        if (chatState.error != null) buildChatErrorBar(ref, messages),
        _buildRangeDiagCard(ref),
        _buildComposer(ref, context, reasoningTier),
      ],
    );
  }

  /// 范围诊断累加卡：有进度才出现，跑完保留最后一版（总评那一帧）。
  /// 跑批前的结局（空书 / 选范围后放弃）不建 run，由 [rangeDiagnosisNoticeProvider]
  /// 挂一句告知，不许静默吞掉。
  Widget _buildRangeDiagCard(WidgetRef ref) {
    final progress = ref.watch(rangeDiagnosisProgressProvider);
    if (progress != null) {
      return DiagnosisRangeCard(
        progress: progress,
        onStop: () =>
            ref.read(rangeDiagnosisStopProvider.notifier).state = true,
      );
    }
    final notice = ref.watch(rangeDiagnosisNoticeProvider);
    if (notice == null) return const SizedBox.shrink();
    return DiagnosisRangeNoticeCard(message: notice);
  }

  /// 头部区（含「更多」菜单的思考档位写入口）。
  /// 拆出 build 是为了守 R-019 单函数 50 行；参数照传，无隐式状态。
  Widget _buildHeader(WidgetRef ref, BuildContext context, String tier) {
    return ChatHeaderSection(
      attitude: attitude,
      attitudeLocked: attitudeLocked,
      primaryRefTitle: primaryRefTitle,
      activePersonaName: activePersonaName,
      suggestion: attitudeSuggestion,
      onOpenSessionDrawer: onOpenSessionDrawer,
      attitudeController: attitudeController,
      session: session,
      reference: reference,
      messages: messages,
      reasoningTier: tier,
      onReasoningTierChange: (key) => _applyTierWrite(
        ref,
        context,
        ref.read(reasoningTierProvider.notifier).setTier(key),
      ),
    );
  }

  /// 底部输入栏区（含「+」上方面板内思考开关的写入口）。
  Widget _buildComposer(WidgetRef ref, BuildContext context, String tier) {
    return ChatComposerSection(
      inputText: inputText,
      isStreaming: chatState.isStreaming,
      chatInputKey: chatInputKey,
      onInputChange: onInputChange,
      teaching: teaching,
      reference: reference,
      // ADR-C122：纯新手模式入口 + novice 期间发送通道（null = 走 handleSend）
      onNoviceMode: onNoviceMode,
      onSendOverride: onSendOverride,
      thinkingEnabled: isThinkingEnabled(tier),
      reasoningTierLabel: reasoningTierOf(tier).label,
      onThinkingToggle: (on) => _applyTierWrite(
        ref,
        context,
        ref.read(reasoningTierProvider.notifier).setThinkingEnabled(on),
      ),
    );
  }

  /// 档位写操作收口：await 前取 messenger（避免跨 async gap 用 BuildContext），
  /// 失败即提示（notifier 内部已回滚乐观更新）。
  Future<void> _applyTierWrite(
    WidgetRef ref,
    BuildContext context,
    Future<bool> pending,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await pending) _notifyTierSaveFailed(messenger);
  }

  /// 档位落库失败提示（两处入口共用同一文案）。
  void _notifyTierSaveFailed(ScaffoldMessengerState messenger) {
    messenger.showSnackBar(const SnackBar(content: Text('档位保存失败，已恢复原设置')));
  }
}

/// 头部状态区：ChatHeader + 态度建议横幅
class ChatHeaderSection extends StatelessWidget {
  final AttitudeLevel attitude;

  /// C129：本会话是否锁定自身态度（true → 头部态度区显「本会话已锁定」）
  final bool attitudeLocked;
  final String? primaryRefTitle;
  final String? activePersonaName;
  final AttitudeSuggestion? suggestion;
  final VoidCallback onOpenSessionDrawer;
  final ChatAttitudeController attitudeController;
  final ChatSessionController session;
  final ChatReferenceController reference;
  final ChatMessagesController messages;

  /// 思考档位（头部「更多」菜单的「思考档位」段）
  final String reasoningTier;
  final ValueChanged<String> onReasoningTierChange;

  const ChatHeaderSection({
    super.key,
    required this.attitude,
    required this.attitudeLocked,
    required this.primaryRefTitle,
    required this.activePersonaName,
    required this.suggestion,
    required this.onOpenSessionDrawer,
    required this.attitudeController,
    required this.session,
    required this.reference,
    required this.messages,
    required this.reasoningTier,
    required this.onReasoningTierChange,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ChatHeader(
          currentAttitude: attitude,
          isAttitudeLocked: attitudeLocked,
          onAttitudeChange: attitudeController.handleAttitudeChange,
          onOpenSessionDrawer: onOpenSessionDrawer,
          onOpenProfile: messages.handleOpenProfile,
          // P0-4c：对话内快速切换保留，另供「管理教练 ›」直达设置页完整管理
          // IA-4（T-20261111-01，舰长 2026-11-11 批）：原落点是**设置首页**
          // （`context.push(AppRoutes.settings)`）⇒ 标签承诺「管理教练」，用户
          // 落地后还要自己再找「教练」卡片点第二次。改为与成长页同路直达，
          // **标签一个字不改**，省一跳。
          onOpenCoachSettings: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const CoachSettingsPage()),
          ),
          // 批次 29：头部 ⋯ 左侧新建对话快捷入口
          onNewSession: session.handleCreateSession,
          primaryRefTitle: primaryRefTitle,
          activePersonaName: activePersonaName,
          onTapPrimaryRef: reference.handleOpenReferences,
          reasoningTier: reasoningTier,
          onReasoningTierChange: onReasoningTierChange,
        ),
        // 批次 12：态度建议横幅（对齐 RN 位于头部下方、内容上方）
        if (suggestion != null)
          AttitudeSuggestionBanner(
            suggestion: suggestion!,
            onAccept: attitudeController.handleAcceptAttitudeSuggestion,
            onDismiss: attitudeController.handleDismissAttitudeSuggestion,
          ),
      ],
    );
  }
}

/// P2 阶段任务区：任务开关 + 鼓励文案 + 活跃问题面板
class ChatTaskSection extends StatelessWidget {
  final ChatState chatState;
  final TeachingPhase phase;
  final bool showTaskPanel;
  final List<ActiveProblemView> activeProblems;
  final VoidCallback onToggle;
  final ChatDiagnosisController diagnosis;

  /// 交互批 #5：自选练习入口（由持有 ref 的父 build 构造闭包，见
  /// `openSelfPracticeSheet`；本组件是 StatelessWidget 无 ref，不就近造）。
  final VoidCallback? onSelfPractice;

  const ChatTaskSection({
    super.key,
    required this.chatState,
    required this.phase,
    required this.showTaskPanel,
    required this.activeProblems,
    required this.onToggle,
    required this.diagnosis,
    this.onSelfPractice,
  });

  @override
  Widget build(BuildContext context) {
    // 批次 10：鼓励文案显示条件（对齐 RN；批 1 起 summary / result 均计入）。
    final hasDiagnosis = chatState.messages.any(
      (m) => isDiagnosisMessageType(m.messageType),
    );
    final encouragementSeed = chatState.messages
        .where((m) => isDiagnosisMessageType(m.messageType))
        .map((m) => m.timestamp)
        .fold<int>(0, (a, b) => a + b);
    final isP2 = phase == TeachingPhase.p2PracticeLoop;
    return Column(
      children: [
        // 批次 18：P2 阶段任务面板开关（对齐 RN chat.tsx L396-400 taskToggle）
        if (isP2)
          TaskToggleBar(
            showTaskPanel: showTaskPanel,
            problemCount: activeProblems.length,
            onTap: onToggle,
          ),
        // 鼓励文案（对齐 RN chat.tsx L404：诊断完成后显示）
        if (hasDiagnosis && !chatState.isStreaming)
          EncouragementText(seed: encouragementSeed),
        // 批次 18：P2 阶段 + 展开时显示活跃问题面板（对齐 RN taskPanelContainer height 200）
        if (isP2 && showTaskPanel)
          SizedBox(
            height: 200,
            child: TaskPanel(
              problems: activeProblems,
              onMarkComplete: diagnosis.handleMarkComplete,
              // 批次75：活跃问题条目移除入口（主观不再追踪）
              onRemove: diagnosis.handleRemoveProblem,
              // 交互批 #5：「练」常驻可达点——页脚自选入口与欢迎态共享
              // chat_self_practice 唯一实现（非空态才显示由 TaskPanel 内部判定）
              onSelfPractice: onSelfPractice,
            ),
          ),
      ],
    );
  }
}

/// 任务面板展开/收起开关条
class TaskToggleBar extends StatelessWidget {
  final bool showTaskPanel;
  final int problemCount;
  final VoidCallback onTap;

  const TaskToggleBar({
    super.key,
    required this.showTaskPanel,
    required this.problemCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: context.palette.background,
          border: Border(bottom: BorderSide(color: context.palette.borderSoft)),
        ),
        child: Row(
          children: [
            Icon(Icons.task_alt, size: 16, color: context.palette.primary),
            const SizedBox(width: 6),
            Text(
              showTaskPanel ? '收起任务' : '任务 ($problemCount)',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: context.palette.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
