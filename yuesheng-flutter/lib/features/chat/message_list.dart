// ─────────────────────────────────────────────────────────────
// MessageList — 消息列表（MVP 版本）
// 复刻 yuesheng-android/src/components/chat/MessageList.tsx
//
// 核心职责：
//   1. 用 ListView.builder 渲染 messages 数组
//   2. 流式时把 streamingContent 包装为虚拟消息追加到末尾
//   3. isStreaming && streamingContent 为空时显示 ThinkingIndicator
//   4. 自动滚动到底部（didUpdateWidget 检测变化 → scrollToBottom）
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../widgets/yue_sheet.dart';
import '../../data/database/database.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/manuscript_repository.dart';
import '../../data/repositories/record_entry_repository.dart';
import '../../features/manuscript/remember_entry_sheet.dart';
import '../../providers/app_providers.dart';
import '../../providers/capability_providers.dart';
import '../../providers/fact_batch_providers.dart';
import '../../providers/practice_providers.dart';
import '../../providers/session_providers.dart';
import '../../config/app_routes.dart';
import '../../services/diagnosis_save_gap.dart';
import '../../types/display_types.dart';
import '../../types/teaching_types.dart';
import '../../widgets/diagnosis_save_gap_notice.dart';
import '../../widgets/fact_batch_card.dart';
import '../../widgets/message_bubble.dart';
import '../../widgets/message_card_dispatcher.dart';
import '../../widgets/premise_teaching_card.dart';
import '../../widgets/practice_result_indicator.dart';
import '../../widgets/practice_task_card.dart';
import '../../theme/app_typography.dart';

class MessageList extends ConsumerStatefulWidget {
  final List<Message> messages;
  final bool isStreaming;
  final String streamingContent;

  /// 批次49：流式阶段标签（诊断/评估等场景 ThinkingIndicator 与流式气泡
  /// 显示阶段化文案；null = 默认「正在思考…」）
  final String? streamStageLabel;
  final Set<String> failedMessageIds;

  /// T-20261221-03 D3：失败消息 id → 失败原因码（气泡重试行分型短语）。
  final Map<String, String> failureReasons;

  /// ADR-0010：未见结束标记的消息（内容可能不完整，只加提示行）
  final Set<String> truncatedMessageIds;
  final void Function(String messageId)? onRetry;
  final void Function(String messageId)? onDelete;

  /// T3 训练系统：当前练习任务（非空时在列表底部渲染练习卡）
  final PracticeTask? activePracticeTask;

  /// T3 训练系统：最近一次训练结果（非空时渲染结果指示器）
  final TrainingResult? trainingResult;

  /// T3 训练系统：练习提交中状态
  final bool isPracticeSubmitting;

  /// T3 训练系统：提交作答回调
  final void Function(String content, TrainingSelfAssessment? assessment)?
  onSubmitPractice;

  /// T3 训练系统：跳过练习回调
  final VoidCallback? onSkipPractice;

  /// T3 训练系统：关闭结果回调
  final VoidCallback? onDismissResult;

  /// T3 训练系统：再试一次（未达标时重新打开练习）
  final VoidCallback? onRetryPractice;

  /// 批次61：Teacher 建议卡「教我原理」回调（参数 = 症候名）
  final ValueChanged<String>? onTeachPrinciple;

  /// 批次81 H1：PhaseSummaryCard「继续训练」回调（重开练习任务）
  final VoidCallback? onContinueTraining;

  /// 批次81 H1：PhaseSummaryCard「查看学员画像」回调（跳能力画像页）
  final VoidCallback? onViewProfile;

  /// 批次81 H1/H2：PhaseSummaryCard「返回对话」/ DiagnosisFailedCard
  /// 「继续对话」回调；失败卡「重试」回调（以原文重发本轮失败消息）
  final VoidCallback? onBackToChat;
  final VoidCallback? onCardRetry;
  final VoidCallback? onContinueChat;

  /// 批次81 H3：PartialAgreementCard「提交反馈/快速选项」回调
  final void Function(String feedback, String? quickOption)?
  onPartialAgreementSubmit;

  /// 批次81 H3：PartialAgreementCard「跳过此症候」回调
  final VoidCallback? onPartialAgreementSkip;

  /// T4 评估报告：messageId → EvaluationData（非空时渲染评估报告面板）
  final Map<String, EvaluationData> evaluationReports;

  /// C78 批次3（FR-10）：messageId → 批次沉淀记录（非空时渲染提示卡）；
  /// ChatPage 传入保持 build 期无 ref 依赖（流式测试可裸 pump）。
  final Map<String, FactBatchRecord> factBatches;

  /// T4 评估报告：关闭指定消息的报告
  final void Function(String messageId)? onDismissEvaluationReport;

  /// E1-b②：评估报告「查看成长记录」回调（跳成长详情页；null 时不渲染入口）
  final VoidCallback? onOpenGrowth;

  /// 空态自定义组件（ChatPage 传 ChatWelcome；未传用默认引导文案）
  final Widget? emptyWidget;

  /// 「保存到文件」：透传给 MessageBubble 操作区（批次 14）
  final void Function(Message message)? onSaveToFile;

  /// ADR-C122：纯新手模式注入后强制滚底（用户主动触发的强意图，列表中部
  /// 也必须立即可见，否则像没反应）；单帧消费（ChatPage 读后即清 flag），
  /// 不改变其他 assistant 追加行为（B18「不劫持」）。
  final bool forceScrollToBottom;

  const MessageList({
    super.key,
    required this.messages,
    required this.isStreaming,
    required this.streamingContent,
    this.streamStageLabel,
    this.failedMessageIds = const {},
    this.truncatedMessageIds = const {},
    this.onRetry,
    this.onDelete,
    this.activePracticeTask,
    this.forceScrollToBottom = false,
    this.trainingResult,
    this.isPracticeSubmitting = false,
    this.onSubmitPractice,
    this.onSkipPractice,
    this.onDismissResult,
    this.onRetryPractice,
    this.onTeachPrinciple,
    this.onContinueTraining,
    this.onViewProfile,
    this.onBackToChat,
    this.onCardRetry,
    this.onContinueChat,
    this.onPartialAgreementSubmit,
    this.onPartialAgreementSkip,
    this.evaluationReports = const {},
    this.factBatches = const {},
    this.onDismissEvaluationReport,
    this.onOpenGrowth,
    this.emptyWidget,
    this.onSaveToFile,
    this.failureReasons = const {},
  });

  @override
  ConsumerState<MessageList> createState() => _MessageListState();
}

class _MessageListState extends ConsumerState<MessageList> {
  final ScrollController _scrollController = ScrollController();

  /// 批次72：点击引用徽章前反查真实性（防改名/删除后跳转落空）：
  /// chapter 删 → SnackBar 不跳；manuscript/file 已删/归档 → SnackBar 不跳。
  Future<void> _handleMentionTap(
    String refType,
    String refId,
    String? manuscriptId,
  ) async {
    final db = ref.read(appDatabaseProvider);
    if (refType == 'chapter') {
      final chapter = await ChapterRepository(db).getChapter(refId);
      if (!mounted) return;
      if (chapter == null) {
        _showMentionGone('该章节已不存在，无法打开');
        return;
      }
      unawaited(
        context.push(
          '/writing/$refId',
          extra: <String, dynamic>{
            'manuscriptId': chapter.manuscriptId,
            'chapterTitle': chapter.title,
          },
        ),
      );
      return;
    }
    // manuscript / file：跳所属作品详情（无 manuscriptId 时回退到 refId）
    final msId = manuscriptId ?? refId;
    final ms = await ManuscriptRepository(db).getManuscript(msId);
    if (!mounted) return;
    if (ms == null || ms.status == 'archived') {
      _showMentionGone('该作品已不存在，无法打开');
      return;
    }
    unawaited(
      context.push(
        AppRoutes.manuscriptDetail,
        extra: <String, dynamic>{'manuscriptId': ms.id, 'title': ms.title},
      ),
    );
  }

  /// 引用对象已失效时的轻提示（不改跳转逻辑，仅拦截落空路径）
  void _showMentionGone(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// C78 批次3（FR-10）/ T-20261207-07：assistant 消息有批次沉淀记录或
  /// 诊断结果未落库登记 → 尾部追加系统提示条（流式虚拟消息 id 不会命中）。
  Widget _withFactBatchCard(Widget child, Message msg) {
    if (msg.role != 'assistant') return child;
    final record = widget.factBatches[msg.id];
    final gap = diagnosisSaveGapStore.contains(msg.id);
    if (record == null && !gap) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        child,
        if (record != null) FactBatchCard(record: record),
        if (gap) const DiagnosisSaveGapNotice(),
      ],
    );
  }

  /// 长按消息 → 操作菜单（复制内容 / 删除）。
  /// 复制不依赖 onDelete（任何消息都可用）；删除沿用确认弹窗流程。
  Widget _buildActionTiles(BuildContext ctx) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(
              Icons.copy_rounded,
              color: context.palette.textPrimary,
            ),
            title: Text('复制内容', style: context.text.body),
            onTap: () => Navigator.pop(ctx, 'copy'),
          ),
          // C147：「记一下」第三项（长按消息 → 确认卡 → 落 record_entry pending）。
          ListTile(
            leading: Icon(
              Icons.bookmark_add_outlined,
              color: context.palette.textPrimary,
            ),
            title: Text('记一下', style: context.text.body),
            onTap: () => Navigator.pop(ctx, 'remember'),
          ),
          if (widget.onDelete != null)
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: context.palette.danger,
              ),
              title: Text('删除', style: context.text.body),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
        ],
      ),
    );
  }

  Future<void> _showMessageActions(Message message) async {
    final action = await showYueModalBottomSheet<String>(
      context: context,
      backgroundColor: context.palette.surface,
      builder: _buildActionTiles,
    );
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(text: message.content));
      // State.context 守卫须用 State 的 mounted（context.mounted 不被 lint 认可）。
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('内容已复制')));
      }
    } else if (action == 'delete') {
      await _showDeleteConfirm(message);
    } else if (action == 'remember') {
      await _handleRemember(message);
    }
  }

  /// C147：长按「记一下」→ 确认卡，proposePending 落 record_entry.pending
  /// （两级裁决：作者在资料库 kept/rejected）。R-009：只搬运作者显式触发摘录。
  Future<void> _handleRemember(Message message) async {
    final bootstrap = ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !mounted) return;
    // 反查主引用作品 id（无主引用回退第一条章节/作品引用，口径同 handleSaveToFile）。
    final refs = await ref
        .read(referenceCapabilityProvider)
        .listReferences(bootstrap.sessionId);
    final primary =
        refs.where((r) => r.isPrimary == 1).firstOrNull ??
        refs.where((r) => r.refType != 'file').firstOrNull;
    if (primary == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先关联一本书籍再记一下')));
      }
      return;
    }
    final manuscriptId = primary.manuscriptId ?? primary.refId;
    if (!mounted) return;
    final result = await showRememberEntrySheet(
      context,
      initialExcerpt: message.content,
    );
    if (result == null || !mounted) return;
    await RecordEntryRepository(ref.read(appDatabaseProvider)).proposePending(
      manuscriptId: manuscriptId,
      sessionId: bootstrap.sessionId,
      messageId: message.id,
      excerpt: result.excerpt,
      targetSection: result.targetSection,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已存入资料库待整理')));
    }
  }

  /// 删除确认对话框（E4：统一标准 showDialog，替代自定义覆盖层）
  Future<void> _showDeleteConfirm(Message message) async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: context.palette.overlay,
      builder: (ctx) => _buildDeleteDialog(ctx),
    );
    if (confirmed == true && widget.onDelete != null) {
      widget.onDelete!(message.id);
    }
  }

  Widget _buildDeleteDialog(BuildContext ctx) {
    return AlertDialog(
      title: Text('确认删除', style: context.text.titleLg),
      content: Text(
        '确定要删除这条消息吗？此操作不可撤销。',
        textAlign: TextAlign.center,
        style: context.text.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          style: AppButtonStyles.secondary,
          child: Text(
            '取消',
            style: TextStyle(
              color: context.palette.textPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(
            backgroundColor: context.palette.danger,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
          ),
          child: Text(
            '删除',
            style: TextStyle(
              color: context.palette.onPrimary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  @override
  void didUpdateWidget(MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 用户主动发送（强意图，ADR-C84）→ 无条件滚到底；B18「不劫持」仅适用流式 token 追加。
    final hasNewUserMessage =
        widget.messages.length > oldWidget.messages.length &&
        widget.messages.any(
          (m) =>
              m.role == 'user' &&
              !oldWidget.messages.any((om) => om.id == m.id),
        );
    // 强制滚底（单帧 flag，ADR-C122）：新手注入 / 会话切换；整体替换（sessionId 变）也强滚到底。
    final hasNewForcedMessage =
        widget.forceScrollToBottom &&
        (widget.messages.length > oldWidget.messages.length ||
            (widget.messages.isNotEmpty &&
                oldWidget.messages.isNotEmpty &&
                widget.messages.first.sessionId !=
                    oldWidget.messages.first.sessionId));
    if (hasNewUserMessage || hasNewForcedMessage) {
      _scrollToBottom();
    } else if ((oldWidget.messages.length != widget.messages.length ||
            oldWidget.streamingContent != widget.streamingContent) &&
        _isAtBottom()) {
      _scrollToBottom();
    }
  }

  /// 用户是否停在列表底部（80px 容差）。无 clients 时视为在底部。
  bool _isAtBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return pos.pixels >= pos.maxScrollExtent - 80;
  }

  /// 强意图滚底（novice 注入 / 会话切换）。
  ///
  /// 真机实测（2026-10-02 logcat）：全新挂载的 ListView 首帧 maxScrollExtent 被
  /// 严重低估（实测 1370 vs 真实 3536），animateTo 会锁死旧目标停在半路。修复 =
  /// 瞬时 jumpTo(max) 强制 sliver 补建尾部 item 暴露真实 extent，下一帧复校、
  /// 增大则再跳，直到 max 收敛；bounded ≤6 帧防不收敛死循环。
  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleAtBottom(0));
  }

  void _settleAtBottom(int attempt) {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final target = pos.maxScrollExtent;
    pos.jumpTo(target);
    // 下一帧复校 max（尾部补建增大 / 顶部回收减小），偏移超 1px 则再跳至收敛。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final shifted =
          (_scrollController.position.maxScrollExtent - target).abs() > 1.0;
      if (shifted && attempt < 6) {
        _settleAtBottom(attempt + 1);
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 会话切换 = 全新挂载（didUpdateWidget 不触发），而 ListView 默认停在顶部；
    // forceScrollToBottom 是单帧强意图，首帧挂载同样滚到底，防切会话后停在顶部。
    if (widget.forceScrollToBottom && widget.messages.isNotEmpty) {
      _scrollToBottom();
    }
    final renderItems = _buildRenderItems();
    final hasThinkingIndicator =
        widget.isStreaming &&
        (widget.streamingContent.isEmpty || _isDiagnosisStage());
    final isEmpty = widget.messages.isEmpty && !widget.isStreaming;
    final practiceWidgets = _buildPracticeWidgets();

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              if (isEmpty)
                _buildEmptyState()
              else
                _buildMessageListView(
                  renderItems,
                  hasThinkingIndicator,
                  practiceWidgets,
                ),
            ],
          ),
        ),
      ],
    );
  }

  bool _isDiagnosisStage() =>
      widget.streamStageLabel?.startsWith('正在诊断') ?? false;

  List<Map<String, dynamic>> _buildRenderItems() {
    final renderItems = <Map<String, dynamic>>[];
    for (final msg in widget.messages) {
      renderItems.add({'type': 'message', 'data': msg});
    }
    final isDiagnosisStage = _isDiagnosisStage();
    if (widget.isStreaming &&
        widget.streamingContent.isNotEmpty &&
        !isDiagnosisStage) {
      renderItems.add({
        'type': 'streaming',
        'data': Message(
          id: '__streaming__',
          sessionId: '',
          role: 'assistant',
          content: widget.streamingContent,
          timestamp: 0,
          messageType: 'chat',
          truncated: 0,
        ),
      });
    }
    return renderItems;
  }

  List<Widget> _buildPracticeWidgets() {
    final practiceWidgets = <Widget>[];
    if (widget.activePracticeTask != null) {
      practiceWidgets.add(
        PracticeTaskCard(
          task: widget.activePracticeTask!,
          submitting: widget.isPracticeSubmitting,
          onSubmit: widget.onSubmitPractice ?? (_, _) {},
          onSkip: widget.onSkipPractice ?? () {},
        ),
      );
    }
    if (widget.trainingResult != null) {
      practiceWidgets.add(
        PracticeResultIndicator(
          result: widget.trainingResult!,
          onDismiss: widget.onDismissResult,
          onRetry: widget.onRetryPractice,
        ),
      );
    }
    return practiceWidgets;
  }

  Widget _buildEmptyState() {
    return widget.emptyWidget ??
        Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.chat_bubble_outline,
                  size: 40,
                  color: context.palette.textTertiary,
                ),
                SizedBox(height: 12),
                Text(
                  '有问题尽管问教练',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: context.palette.textSecondary,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '写作遇到卡壳、不知道怎么改，直接问就行',
                  style: TextStyle(
                    fontSize: 13,
                    color: context.palette.textTertiary,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
  }

  Widget _buildMessageListView(
    List<Map<String, dynamic>> renderItems,
    bool hasThinkingIndicator,
    List<Widget> practiceWidgets,
  ) {
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      itemCount:
          renderItems.length +
          (hasThinkingIndicator ? 1 : 0) +
          practiceWidgets.length,
      itemBuilder: (context, index) => _buildMessageItem(
        index,
        renderItems,
        hasThinkingIndicator,
        practiceWidgets,
      ),
    );
  }

  Widget _buildMessageItem(
    int index,
    List<Map<String, dynamic>> renderItems,
    bool hasThinkingIndicator,
    List<Widget> practiceWidgets,
  ) {
    if (hasThinkingIndicator && index == renderItems.length) {
      return _buildThinkingIndicatorItem();
    }
    final practiceIndex =
        index - renderItems.length - (hasThinkingIndicator ? 1 : 0);
    if (practiceIndex >= 0) {
      return _buildPracticeItem(practiceIndex, practiceWidgets);
    }
    final item = renderItems[index];
    final msg = item['data'] as Message;
    final isStreamingBubble = item['type'] == 'streaming';
    final isFailed = widget.failedMessageIds.contains(msg.id);
    final isTruncated = widget.truncatedMessageIds.contains(msg.id);
    final cardItem = _buildCardItem(msg, isStreamingBubble, isFailed);
    if (cardItem != null) return cardItem;
    final bubble = _buildBubbleItem(
      msg,
      isStreamingBubble,
      isFailed,
      isTruncated,
    );
    // T-20261110-13：触发轮回应下方附「题材定位·教练笔记卡」（每会话首张）
    if (msg.role == 'assistant' &&
        PremiseTeachingCard.shouldAttachCard(renderItems, index)) {
      return Column(
        children: [
          bubble,
          const SizedBox(height: AppSpacing.sm),
          const PremiseTeachingCard(),
        ],
      );
    }
    return bubble;
  }

  Widget _buildThinkingIndicatorItem() {
    return RepaintBoundary(
      key: const ValueKey('msg-item-thinking'),
      child: ThinkingIndicator(label: widget.streamStageLabel),
    );
  }

  Widget _buildPracticeItem(int practiceIndex, List<Widget> practiceWidgets) {
    return RepaintBoundary(
      key: ValueKey('msg-item-practice-$practiceIndex'),
      child: practiceWidgets[practiceIndex],
    );
  }

  Widget? _buildCardItem(Message msg, bool isStreamingBubble, bool isFailed) {
    final card = dispatchMessageCard(
      context: context,
      msg: msg,
      isStreamingBubble: isStreamingBubble,
      evaluationReport: widget.evaluationReports[msg.id],
      onTeachPrinciple: widget.onTeachPrinciple,
      onDismissEvaluationReport: widget.onDismissEvaluationReport != null
          ? () => widget.onDismissEvaluationReport!(msg.id)
          : null,
      onOpenGrowth: widget.onOpenGrowth,
      onContinueTraining: widget.onContinueTraining,
      onViewProfile: widget.onViewProfile,
      onBackToChat: widget.onBackToChat,
      onRetry: widget.onCardRetry,
      onContinueChat: widget.onContinueChat,
      onPartialAgreementSubmit: widget.onPartialAgreementSubmit,
      onPartialAgreementSkip: widget.onPartialAgreementSkip,
    );
    if (card == null) return null;
    return RepaintBoundary(
      key: ValueKey('msg-item-${msg.id}'),
      child: _withFactBatchCard(
        GestureDetector(
          onLongPress: () => _showMessageActions(msg),
          child: card,
        ),
        msg,
      ),
    );
  }

  Widget _buildBubbleItem(
    Message msg,
    bool isStreamingBubble,
    bool isFailed,
    bool isTruncated,
  ) {
    final streamBubble = MessageBubble(
      message: msg,
      isStreaming: isStreamingBubble,
      isFailed: isFailed,
      isTruncated: isTruncated,
      failureReason: widget.failureReasons[msg.id],
      onRetry: isFailed || isTruncated ? widget.onRetry : null,
      onLongPress: _showMessageActions,
      onSaveToFile: widget.onSaveToFile,
      onMentionTap: _handleMentionTap,
    );
    if (isStreamingBubble && widget.streamStageLabel != null) {
      return RepaintBoundary(
        key: ValueKey('msg-item-${msg.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: AppSpacing.md,
                bottom: AppSpacing.xxs,
              ),
              child: Text(
                widget.streamStageLabel!,
                style: context.text.microCaption,
              ),
            ),
            streamBubble,
          ],
        ),
      );
    }
    return RepaintBoundary(
      key: ValueKey('msg-item-${msg.id}'),
      child: _withFactBatchCard(streamBubble, msg),
    );
  }
}

/// 思考指示器（流式启动但尚未收到 token 时显示）
///
/// 显示旋转 loading + 阶段化文案（批次49：诊断/评估场景传入 [label]，
/// null = 默认「正在思考…」），位置左对齐，灰调配色。
class ThinkingIndicator extends StatelessWidget {
  final String? label;

  const ThinkingIndicator({super.key, this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(width: 8),
          Text(label ?? '正在思考…', style: context.text.subBody),
        ],
      ),
    );
  }
}
