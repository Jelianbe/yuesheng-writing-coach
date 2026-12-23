// ─────────────────────────────────────────────────────────────
// chat_messages_controller — 聊天页消息/引导/画像动作控制器
//
// 从 chat_messages.dart（原 part/extension）真分解而来：
//   handleOpenProfile / handleContinueTraining / handleViewProfile
//   / handleFocusChatInput / handlePartialAgreementSubmit
//   / handlePartialAgreementSkip / handleRetry / handleDelete
//   / handleOnboardingComplete / handleOnboardingSkip / maybeShowPrivacyNotice
//
// 依赖经 [ChatPageHost] 显式注入；发送委托 [ChatTeachingController]。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/database/database.dart' show Message;
import '../../data/repositories/app_state_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/practice_providers.dart';
import '../../providers/session_providers.dart';
import '../../services/diagnosis_retry_archive.dart';
import '../../config/app_routes.dart';
import 'chat_page_host.dart';
import 'chat_teaching_controller.dart';
import '../../services/failure_round_scope.dart';
import '../../widgets/partial_agreement_card.dart';
import '../writing/writing_coach_panel_interactions.dart';
import '../../widgets/privacy_notice_dialog.dart';
import '../landing/landing_gate.dart';
import '../../config/svc_copy.dart';

/// 聊天页消息与画像相关动作
class ChatMessagesController {
  final ChatPageHost host;
  final ChatTeachingController teaching;

  ChatMessagesController(this.host, this.teaching);

  /// 更多菜单「画像」：跳转能力画像页（对齐 RN onOpenProfile）。
  /// 批次78：pushNamed 误用（go_router 路由不注册 Navigator 命名表，点击必失败）→ push
  void handleOpenProfile() {
    if (!host.mounted) return;
    host.context.push(AppRoutes.growthDetail);
  }

  /// H1 PhaseSummaryCard「继续训练」→ 重开上次练习任务（再练一轮，T3 训练系统）
  void handleContinueTraining() {
    host.ref.read(practiceStoreProvider.notifier).retryPractice();
  }

  /// H1 PhaseSummaryCard「查看学员画像」→ 能力画像页（复用批次78修复入口）
  void handleViewProfile() => handleOpenProfile();

  /// E1-b②：评估报告面板「查看成长记录」→ 成长详情页
  /// （同跳 [AppRoutes.growthDetail]，复用批次78 修复的 push 入口）
  void handleOpenGrowth() => handleOpenProfile();

  /// 失败卡 / 错误条「重试」→ 重发最后一条失败的 user 消息；无失败消息 ⇒ null。
  void Function()? get retryLastFailed {
    final state = host.ref.read(chatStoreProvider);
    final lastId = state.failedMessageIds.isEmpty
        ? null
        : state.failedMessageIds.last;
    if (lastId == null) return null;
    return () => handleRetry(lastId);
  }

  /// H1「返回对话」/ H2「补充内容」「继续对话」→ 聚焦输入框继续对话
  void handleFocusChatInput() {
    host.chatInputKey.currentState?.focusInput();
  }

  /// H3 PartialAgreementCard 提交反馈 / 快速选项 →
  /// 以用户消息发给教练并请求调整诊断（杜绝静默清空：反馈已真实落库为消息）
  void handlePartialAgreementSubmit(String feedback, String? quickOption) {
    if (host.ref.read(chatStoreProvider).isStreaming) return;
    final detail = quickOption != null
        ? quickOptionLabel(quickOption)
        : feedback;
    if (detail.trim().isEmpty) return;
    // 发送文案真源：writing_coach_panel_interactions.buildPartialAgreementMessage
    // （原本文件手抄同文「我对刚才的诊断结果有不同看法：…」已删除）。
    teaching.handleSend(buildPartialAgreementMessage(feedback, quickOption));
  }

  /// H3 PartialAgreementCard 跳过此症候 → 以用户消息请求重新诊断
  void handlePartialAgreementSkip() {
    if (host.ref.read(chatStoreProvider).isStreaming) return;
    teaching.handleSend(buildPartialAgreementSkipMessage());
  }

  /// 重试失败轮：先收口本轮失败态（失败 user 行 + 同轮失败卡 / 半截行），
  /// 再以原文重发（AC1）。
  ///
  /// 锚点可能是失败 user 行、半截 assistant 行或失败卡行；范围判定见
  /// [failureRoundBodyIds]。删 user 行与删卡同一段流程完成，避免旧卡成孤儿；
  /// 任一删除失败只留痕、不阻断重发。
  Future<void> handleRetry(String failedMessageId) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;

    final chatState = host.ref.read(chatStoreProvider);
    final userIndex = locateRoundUserIndex(chatState.messages, failedMessageId);
    if (userIndex == null) return;
    final failedUser = chatState.messages[userIndex];

    // 本轮随重试一并收口的失败卡 / 半截行（不含 user 行本身）。
    final bodyIds = failureRoundBodyIds(chatState.messages, failedMessageId);
    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));

    // `T-20261210-03` AC2：**删前归档**（只写长度 + 前缀 hash，不存正文）。
    await _archiveFailureRound(chatState.messages, bodyIds, failedUser.id);

    // DB 逐行删除：单行失败不影响其它行，也不阻断重发。
    for (final bodyId in bodyIds) {
      try {
        await sessionRepo.deleteMessage(bootstrap.sessionId, bodyId);
      } catch (e) {
        debugPrint('[RetryCleanup] DB 删除失败卡/半截行失败: $bodyId error=$e');
      }
    }
    try {
      await sessionRepo.deleteMessage(bootstrap.sessionId, failedUser.id);
    } catch (e) {
      debugPrint('[RetryCleanup] DB 删除失败 user 行失败: $e');
    }

    // 内存侧同批移除 + 解除失败标记（DB 删除失败残留行由后续清理入口处理）。
    final store = host.ref.read(chatStoreProvider.notifier);
    bodyIds.forEach(store.removeMessage);
    store
      ..removeMessage(failedUser.id)
      ..clearMessagesFailed([failedUser.id, ...bodyIds]);

    await teaching.handleSend(failedUser.content);
  }

  /// `T-20261210-03` AC2：删前归档本轮被删的行。
  ///
  /// 重试收口是物理 `delete`，删完就没有任何入口能回答「删掉的是什么」；
  /// 归档只写长度 + 前缀 hash（不存正文，AC3）。**写失败不阻断重试** ——
  /// 归档是举证手段，不能把用户主动的重试卡死。
  Future<void> _archiveFailureRound(
    List<Message> messages,
    List<String> bodyIds,
    String failedUserId,
  ) async {
    try {
      final wanted = {...bodyIds, failedUserId};
      final candidates = [
        for (final m in messages)
          if (wanted.contains(m.id))
            ArchiveCandidate(
              messageId: m.id,
              role: m.role,
              messageType: m.messageType,
              content: m.content,
            ),
      ];
      final written = await DiagnosisRetryArchive(
        host.ref.read(appDatabaseProvider),
      ).archiveRows(candidates);
      debugPrint('[RetryCleanup] 归档 $written/${candidates.length} 行（只存长度+指纹）');
    } catch (e) {
      debugPrint('[RetryCleanup] 归档写入失败（不阻断重试）: $e');
    }
  }

  /// 删除消息：从 DB 删除 + 从内存列表移除
  Future<void> handleDelete(String messageId) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) {
      debugPrint('[ChatPage] 删除失败：bootstrap 为空');
      if (host.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(const SnackBar(content: Text('当前不可用，请稍后再试')));
      }
      return;
    }

    debugPrint(
      '[ChatPage] 开始删除消息 sessionId=${bootstrap.sessionId} messageId=$messageId',
    );
    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));
    try {
      await sessionRepo.deleteMessage(bootstrap.sessionId, messageId);
      debugPrint('[ChatPage] DB 删除成功 messageId=$messageId');
    } catch (e) {
      debugPrint('[ChatPage] DB 删除失败 messageId=$messageId error=$e');
      // P0-3 修复：不要 rethrow 让页面炸，给用户明确失败反馈
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('删除'))));
      }
      return;
    }
    host.ref.read(chatStoreProvider.notifier).removeMessage(messageId);
    debugPrint('[ChatPage] 内存列表移除完成 messageId=$messageId');
  }

  /// v0.1 发布批：首启流程结束后一次性隐私与费用告知（ADR-C122 起由
  /// 纯新手模式落库后触发；问卷路径已退役）。
  Future<void> maybeShowPrivacyNotice() async {
    if (!host.mounted) return;
    final appState = AppStateRepository(host.ref.read(appDatabaseProvider));
    await maybeShowPrivacyNoticeOnce(
      host.context,
      appState,
      isWeb: isWebSurface(),
    );
  }
}
