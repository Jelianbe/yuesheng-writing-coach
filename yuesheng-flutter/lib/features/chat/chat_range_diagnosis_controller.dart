// ─────────────────────────────────────────────────────────────
// chat_range_diagnosis_controller — 把「诊断」这句话接到范围诊断上
//
// 位置选择：挂在 `ChatTeachingController.handleSend` 的唯一漏斗上（`rangeDiagnosisTaker`），
// 不去改 `onSendOverride`——那条路一改会把快问快答通道和新手模式一起关掉。
//
// 三条纪律（2026-12-29 修接线回归）：
//   1. **只接管整句命令**（`isRangeDiagnosisCommand`），不抢「这段诊断说得对吗」；
//   2. **接管也走原有对话流**：用户消息照常落库上屏、输入框立即清空、每章诊断
//      卡落库后实时刷进消息列表——绝不另起一套不刷消息列表的并行黑箱；
//   3. **范围认显式引用**：`@某章 诊断` 只诊断该章；`@作品 诊断` 诊断该书；不带 @
//      或三按钮「整本诊断」走既有会话书级回退（整本），不擅自改纯命令默认口径。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
import '../../contracts/mention_capability.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/session_repository.dart';
import '../../data/database/database.dart';
import '../../providers/app_providers.dart';
import '../../providers/capability_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/range_diagnosis_providers.dart';
import '../../providers/session_providers.dart';
import '../../services/chapter_diagnosis_service.dart';
import '../../services/diagnosis_read_prefetch.dart';
import '../../services/diagnosis_run.dart';
import '../../services/range_diagnosis_launcher.dart';
import '../chat/chat_page_host.dart';
import '../chat/chat_page_host.dart' show ChatPageHost;
import '../../widgets/diagnosis_scope_sheet.dart';
import '../../widgets/yue_sheet.dart' show showYueModalBottomSheet;
import '../../services/diagnosis_scope.dart';
import 'chat_mention_resolver.dart';

typedef _RangeTarget = ({String manuscriptId, String? chapterId});

/// 范围诊断在聊天页的前台动作。
class ChatRangeDiagnosisController {
  final ChatPageHost host;

  ChatRangeDiagnosisController(this.host);

  /// 消息刷新序号：并发触发的多次重读只认最后一次结果，防旧快照覆盖新列表。
  int _reloadSeq = 0;

  /// 发送前分流：返回 true = 这句话已被范围诊断接管，别再发普通消息。
  Future<bool> tryStart(MentionOutcome mention) async {
    if (!isRangeDiagnosisCommand(mention.text)) return false;
    return startDiagnosis(
      mentions: mention.mentions,
      userText: mention.text,
      referencesJson: mention.referencesJson,
    );
  }

  /// 按当前会话或显式 @ 引用起一轮范围诊断（三按钮「整本诊断」调无参跑整本）。
  Future<bool> startDiagnosis({
    List<ParsedMention> mentions = const [],
    String? userText,
    String? referencesJson,
  }) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return false;
    final sessionId = bootstrap.sessionId;
    final db = host.ref.read(appDatabaseProvider);
    final target = await _resolveTarget(mentions, sessionId, db);
    if (target == null || !host.mounted) return false;

    // 与普通发送一致：user 气泡先落库上屏、输入框立即清空（ADR-C84），再开跑。
    if (userText != null && userText.trim().isNotEmpty) {
      await _persistUserBubble(db, sessionId, userText, referencesJson);
    }
    if (!host.mounted) return true;
    host.setInputText('');

    host.ref
        .read(chatStoreProvider.notifier)
        .setStreaming(true, stageLabel: '正在准备范围诊断…');
    host.ref.read(rangeDiagnosisStopProvider.notifier).state = false;
    host.ref.read(rangeDiagnosisProgressProvider.notifier).state = null;
    host.ref.read(rangeDiagnosisNoticeProvider.notifier).state = null;
    await _launchAndSync(db, sessionId, target);
    return true;
  }

  Future<_RangeTarget?> _resolveTarget(
    List<ParsedMention> mentions,
    String sessionId,
    AppDatabase db,
  ) async {
    ParsedMention? chMention;
    ParsedMention? msMention;
    for (final m in mentions) {
      if (m.refType == 'chapter' && chMention == null) chMention = m;
      if (m.refType == 'manuscript' && msMention == null) msMention = m;
    }
    if (chMention != null) {
      final ch = await ChapterRepository(db).getChapter(chMention.refId);
      return ch == null
          ? null
          : (manuscriptId: ch.manuscriptId, chapterId: ch.id);
    }
    if (msMention != null) {
      return (manuscriptId: msMention.refId, chapterId: null);
    }
    final target = await boundChapterTargetFor(
      sessionRepo: SessionRepository(db),
      chapterRepo: ChapterRepository(db),
      referenceRepo: host.ref.read(referenceCapabilityProvider),
      sessionId: sessionId,
    );
    final mid = target.manuscriptId;
    if (mid == null || mid.isEmpty) return null;
    return (manuscriptId: mid, chapterId: null);
  }

  Future<void> _persistUserBubble(
    AppDatabase db,
    String sessionId,
    String text,
    String? referencesJson,
  ) async {
    final repo = SessionRepository(db);
    final id = await repo.addMessage(
      sessionId,
      'user',
      text,
      referencesJson: referencesJson,
    );
    final msg = await repo.getMessage(id);
    if (!host.mounted || msg == null) return;
    host.ref.read(chatStoreProvider.notifier).addMessage(msg);
  }

  Future<void> _launchAndSync(
    AppDatabase db,
    String sessionId,
    _RangeTarget target,
  ) async {
    try {
      final result = await _launcher(db).launch(
        sessionId: sessionId,
        manuscriptId: target.manuscriptId,
        onlyChapterId: target.chapterId,
        askRange: _askRange,
        shouldStop: () => host.ref.read(rangeDiagnosisStopProvider),
        onProgress: (p) {
          if (!host.mounted) return;
          host.ref.read(rangeDiagnosisProgressProvider.notifier).state = p;
          unawaited(_reloadMessages(db, sessionId));
        },
      );
      if (!host.mounted) return;
      _applyNotice(result.kind);
    } finally {
      await _reloadMessages(db, sessionId);
      if (host.mounted) {
        host.ref.read(chatStoreProvider.notifier).setStreaming(false);
      }
    }
  }

  /// 把 DB 里已落库的教练评语 / diagnosis_summary / 建议卡刷进聊天消息列表。
  Future<void> _reloadMessages(AppDatabase db, String sessionId) async {
    final seq = ++_reloadSeq;
    final messages = await SessionRepository(db).listMessages(sessionId);
    if (!host.mounted || seq != _reloadSeq) return;
    final active = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (active?.sessionId != sessionId) return;
    host.ref.read(chatStoreProvider.notifier).setMessages(messages);
  }

  /// 按启动结局置告知文案（空书 / 取消两类不落判词；ran 不提示）。
  void _applyNotice(RangeLaunchKind kind) {
    final chat = host.ref.read(chatStoreProvider.notifier);
    switch (kind) {
      case RangeLaunchKind.nothingToRun:
        chat.cancelStreaming();
        if (host.mounted) host.setInputText('');
        host.ref.read(rangeDiagnosisNoticeProvider.notifier).state =
            kDiagnosisNoSourceNotice(NoSourceReason.noManuscriptBody);
      case RangeLaunchKind.cancelled:
        chat.cancelStreaming();
        host.ref.read(rangeDiagnosisNoticeProvider.notifier).state =
            '这一轮没跑，没有落下判词。';
      case RangeLaunchKind.ran:
        break;
    }
  }

  /// 用户按「先停在这里」：只置旗，当前章跑完就停（已跑的章保留）。
  void requestStop() =>
      host.ref.read(rangeDiagnosisStopProvider.notifier).state = true;

  /// 超阈值时弹范围确认卡；返回 null = 用户放弃。
  Future<({int fromNo, int toNo})?> _askRange(
    DiagnosisScope defaultScope,
  ) async {
    if (!host.mounted) return null;
    ({int fromNo, int toNo})? picked;
    await showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (_) => DiagnosisScopeSheet(
        manuscriptTitle: host.primaryRefTitle ?? '这本书',
        chapters: defaultScope.chapters,
        initialFrom: defaultScope.fromNo,
        initialTo: defaultScope.toNo,
        onConfirm: (fromNo, toNo) => picked = (fromNo: fromNo, toNo: toNo),
      ),
    );
    return picked;
  }

  RangeDiagnosisLauncher _launcher(AppDatabase db) => RangeDiagnosisLauncher(
    db: db,
    store: DiagnosisRunStore(db),
    service: _service(),
  );

  ChapterDiagnosisService _service() {
    final chatService = host.ref.read(chatServiceProvider);
    return ChapterDiagnosisService(
      db: host.ref.read(appDatabaseProvider),
      llmClient: host.ref.read(llmClientProvider),
      commit:
          ({
            required sessionId,
            required fullContent,
            chapterContent,
            discovery,
            chunkBreakdown,
            targetRefType,
            targetRefId,
          }) async {
            await chatService.commitDiagnosisFromContent(
              sessionId: sessionId,
              fullContent: fullContent,
              chapterContent: chapterContent,
              discovery: discovery,
              chunkBreakdown: chunkBreakdown,
              targetRefType: targetRefType,
              targetRefId: targetRefId,
              // 批量跑批：教师流落库后再起步观察尾，避免观察尾抢闸门导致教师建议卡丢失。
              deferEntryObservation: true,
            );
            // 等上一章的观察尾任务收尾再放下一章进闸门：尾任务持全局闸门跑入口
            // 观察，不等它收尾就进下一章，分块请求会撞闸门快速失败（假跑/暂停）。
            await chatService.drainPendingDiagnosisTail();
          },
      applyDisabled: (ids) => chatService.disabledSyndromeIds = ids,
    );
  }
}
