// ─────────────────────────────────────────────────────────────
// chat_diagnosis_controller — 聊天页诊断/活跃问题动作控制器
//
// 从 chat_teaching.dart（原 part/extension）真分解而来：handleAutoDiagnose /
//   loadActiveProblems / handleMarkComplete / handleRemoveProblem。原 76 行超限方法拆为
//   handleAutoDiagnose + _showTooShortSnack + _runDiagnosis + _finalizeDiagnosis（R-019）。
// 2026-12-27：单章诊断的取料/跑/落库搬进 [ChapterDiagnosisService]（范围诊断要循环调用），
//   本文件只剩装配 + 流式增量 + 按去向分派（分块链已落库 / 短文链交老师）。
// 依赖经 [ChatPageHost] 显式注入；回退发送委托 [ChatTeachingController]。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_theme.dart';
import '../../config/shared_constants.dart';
import '../../data/database/database.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/growth_dirty_signal.dart';
import '../../providers/session_providers.dart';
import '../../services/chapter_diagnosis_service.dart';
import '../../services/discovery_chat_pilot.dart';
import '../../services/progressive_diagnosis.dart';
import '../../services/progressive_diagnosis_guard.dart';
import '../../services/source_plane_capture.dart';
import '../../services/verification_gate.dart';
import 'chat_page_host.dart';
import 'chat_teaching_controller.dart';
import '../../theme/app_typography.dart';
import '../../config/app_palette.dart';

/// 聊天页诊断与活跃问题动作
class ChatDiagnosisController {
  final ChatPageHost host;
  final ChatTeachingController teaching;

  ChatDiagnosisController(this.host, this.teaching);

  /// 批次 13 自动诊断（对齐 RN sendDiagnosisMessage）：长文走分块链，短文走单次诊断 prompt。
  Future<void> handleAutoDiagnose(String chapterId) async {
    // 清空 pending，避免重复触发（对齐 RN diagnosisStartedRef）
    host.ref.read(pendingDiagnosisChapterProvider.notifier).state = null;
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;

    final db = host.ref.read(appDatabaseProvider);
    // W-15-B：messenger 在首个 await 前捕获（host.context 跨 async gap 会触发 lint）。
    final messenger = ScaffoldMessenger.of(host.context);
    // 先上屏 loading：等待落盘期间用户看到「正在准备诊断内容…」而非无响应。
    host.ref
        .read(chatStoreProvider.notifier)
        .setStreaming(true, stageLabel: '正在准备诊断内容…');
    try {
      final outcome = await _waitForDiagnosableChapter(db, chapterId);
      if (!host.mounted) return;
      final chapter = outcome.chapter;
      if (chapter == null) {
        // 轮询超时仍不可诊断——上传落盘未完成或正文不足，给明确提示而非静默。
        host.ref.read(chatStoreProvider.notifier).cancelStreaming();
        if (outcome.tooShort) {
          _showTooShortSnack();
        } else {
          _showContentNotReadySnack();
        }
        return;
      }
      // B0c 后半件：诊断发起前留 D2 源面快照（纯仪器，失败不阻断主链）。
      unawaited(
        captureDiagnosisSourcePlane(
          chapterText: chapter.content,
          loader: sessionMessageLoader(db, bootstrap.sessionId),
        ),
      );
      await _runDiagnosis(chapter, bootstrap);
      markGrowthDirty(host.ref); // T-20261201-02 D1-c：诊断已落库 ⇒ 置脏
    } on ProgressiveMergeOverBudget catch (e) {
      _showDiagnoseFailureSnack(messenger, e.userMessage);
    } catch (e) {
      // 诊断失败不打断页面；分片链明确失败（批 B）给诚实提示，其余交 onError / finally 复位。
      if (e is ProgressiveDiagnosisFailed) {
        _showDiagnoseFailureSnack(messenger, e.userMessage);
      }
    } finally {
      if (host.mounted) await _finalizeDiagnosis(bootstrap.sessionId);
    }
  }

  /// merge 预算拒发（W-15-B B1）与分片链明确失败（批 B）共用的提示：
  /// 停掉转圈 + 把「不甩锅」的说明显示出来（两处文案分别来自各自异常）。
  void _showDiagnoseFailureSnack(
    ScaffoldMessengerState messenger,
    String message,
  ) {
    if (!host.mounted) return;
    host.ref.read(chatStoreProvider.notifier).cancelStreaming();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  /// 轮询等待章节正文落盘可见。上传即诊断时章节行可能刚由导入事务写入，首次
  /// getChapter 可能拿不到或 content 为空。最多等 ~1s（10×100ms）；返回
  /// (chapter: 就绪章节 / null, tooShort: 章节已在但正文不足门槛)。
  Future<({Chapter? chapter, bool tooShort})> _waitForDiagnosableChapter(
    AppDatabase db,
    String chapterId,
  ) {
    return waitForDiagnosableChapter(
      fetch: () => ChapterRepository(db).getChapter(chapterId),
    );
  }

  /// 内容尚未就绪（上传落盘未完成）提示。
  void _showContentNotReadySnack() {
    ScaffoldMessenger.of(
      host.context,
    ).showSnackBar(const SnackBar(content: Text('章节内容尚未就绪，请稍候再试一次')));
  }

  /// 章节过短提示（对齐 RN 内容校验分支）。
  void _showTooShortSnack() {
    ScaffoldMessenger.of(host.context).showSnackBar(
      const SnackBar(
        content: Text('章节内容少于 ${UILimits.diagnosisWordThreshold} 字，请先编辑章节'),
      ),
    );
  }

  /// 单章诊断：取料/跑/落库在 [ChapterDiagnosisService]（可循环调用），
  /// 这里只做「接流式增量 + 按去向分派」——范围诊断要循环，所以这层必须薄。
  Future<void> _runDiagnosis(
    Chapter chapter,
    SessionBootstrapState bootstrap,
  ) async {
    final outcome = await diagnosisService().diagnose(
      chapter: chapter,
      sessionId: bootstrap.sessionId,
      onDelta: (delta) => host.ref
          .read(chatStoreProvider.notifier)
          .appendStreamingContent(delta),
    );
    if (outcome.route == ChapterDiagnosisRoute.teaching) {
      await teaching.handleSend(
        '请诊断本章：《${chapter.title}》',
        stageLabel: '正在诊断本章…',
        chapterFullText: chapter.content,
        chapterPosition: outcome.position,
      );
      unawaited(_runDiscoveryPilot(chapter));
    }
  }

  /// 装配单章诊断服务（chat 页侧的依赖注入点；范围诊断复用同一个实例）。
  ///
  /// 只把「落库」和「禁用症候」两件事以函数形式递进去——服务不认 ChatService 那七件依赖，
  /// 这样范围诊断循环调用时不必再拖 chat 页的装配。
  ChapterDiagnosisService diagnosisService() {
    final chatService = host.ref.read(chatServiceProvider);
    return ChapterDiagnosisService(
      db: host.ref.read(appDatabaseProvider),
      llmClient: host.ref.read(llmClientProvider),
      commit: chatService.commitDiagnosisFromContent,
      applyDisabled: (ids) => chatService.disabledSyndromeIds = ids,
    );
  }

  /// 落点乙试点（裁点甲 · R-027 已批 · T-20261109-01）：短链发现调用入候选区。
  Future<void> _runDiscoveryPilot(Chapter chapter) {
    return runChatChainDiscoveryForChapter(
      gate: productionVerificationGate(),
      llmClient: host.ref.read(llmClientProvider),
      chapter: chapter,
    );
  }

  /// 诊断收尾：复位流式标志并回读消息列表。
  Future<void> _finalizeDiagnosis(String sessionId) async {
    host.ref.read(chatStoreProvider.notifier).setStreaming(false);
    final messages = await SessionRepository(
      host.ref.read(appDatabaseProvider),
    ).listMessages(sessionId);
    host.ref.read(chatStoreProvider.notifier).setMessages(messages);
  }

  /// 批次 18 活跃问题面板：加载当前会话活跃问题列表。
  Future<void> loadActiveProblems(String sessionId) async {
    try {
      final problems = await DiagnosisRepository(
        host.ref.read(appDatabaseProvider),
      ).listActiveProblems(sessionId);
      if (host.mounted) host.setActiveProblems(problems);
    } catch (_) {
      // 加载失败保持空列表，静默
    }
  }

  /// 批次 18 活跃问题面板：标记症候已完成（resolveProblem + 重载）。
  Future<void> handleMarkComplete(String syndromeId) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    await DiagnosisRepository(
      host.ref.read(appDatabaseProvider),
    ).resolveProblem(bootstrap.sessionId, syndromeId);
    await loadActiveProblems(bootstrap.sessionId);
  }

  /// 移除活跃问题条目（软移除 + 重载 + 8 秒撤销兜底，T-20261214-01）。
  Future<void> handleRemoveProblem(String syndromeId) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    if (!await _confirmRemoveProblem()) return;
    await DiagnosisRepository(
      host.ref.read(appDatabaseProvider),
    ).removeProblem(bootstrap.sessionId, syndromeId);
    await loadActiveProblems(bootstrap.sessionId);
    if (host.mounted) _showRemoveUndo(bootstrap.sessionId, syndromeId);
  }

  Future<bool> _confirmRemoveProblem() async {
    final ok = await showDialog<bool>(
      context: host.context,
      barrierDismissible: true,
      barrierColor: host.context.palette.overlay,
      builder: (ctx) => AlertDialog(
        title: Text('移除问题', style: ctx.text.titleLg),
        content: Text(
          '确定要从练习任务中移除这个问题吗？\n移除后可在「教学资料」底部恢复，8 秒内也可撤销。',
          textAlign: TextAlign.center,
          style: ctx.text.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              '取消',
              style: TextStyle(color: host.context.palette.textPrimary),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: host.context.palette.danger,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
            child: Text(
              '移除',
              style: TextStyle(color: host.context.palette.onPrimary),
            ),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// 8 秒撤销 Snackbar：捕获移除时的 sessionId，不随后续切会话漂移。
  void _showRemoveUndo(String originSessionId, String syndromeId) {
    ScaffoldMessenger.of(host.context).showSnackBar(
      SnackBar(
        content: const Text('已移除'),
        duration: const Duration(seconds: 8),
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _undoRemove(originSessionId, syndromeId),
        ),
      ),
    );
  }

  Future<void> _undoRemove(String sessionId, String syndromeId) async {
    try {
      await DiagnosisRepository(
        host.ref.read(appDatabaseProvider),
      ).restoreProblem(sessionId, syndromeId);
      final current = host.ref.read(sessionBootstrapProvider).valueOrNull;
      if (host.mounted && current?.sessionId == sessionId) {
        await loadActiveProblems(sessionId);
      }
    } catch (_) {
      // 边界层失败不崩；超时后仍可走教学资料页长尾入口恢复
    }
  }
}

/// 轮询等待章节正文落盘可见（可测纯逻辑，不依赖 host）。
///
/// 上传即诊断时，章节行/正文可能刚由导入事务写入，首次读取拿不到或为空。
/// 这里最多轮询 [maxAttempts] 次、每次间隔 [delay]，直到读到正文达到
/// [threshold] 字数的章节；仍不可诊断则返回 (chapter: null, tooShort: …)，
/// 让调用方给可见提示而不是发空诊断。[fetch] 注入便于测试模拟「稍后才落盘」。
Future<({Chapter? chapter, bool tooShort})> waitForDiagnosableChapter({
  required Future<Chapter?> Function() fetch,
  int threshold = UILimits.diagnosisWordThreshold,
  int maxAttempts = 10,
  Duration delay = const Duration(milliseconds: 100),
}) async {
  Chapter? lastSeen;
  for (var i = 0; i < maxAttempts; i++) {
    Chapter? chapter;
    try {
      chapter = await fetch();
    } catch (_) {
      chapter = null;
    }
    if (chapter != null) {
      lastSeen = chapter;
      if (chapter.content.trim().length >= threshold) {
        return (chapter: chapter, tooShort: false);
      }
    }
    await Future<void>.delayed(delay);
  }
  return (chapter: null, tooShort: lastSeen != null);
}
