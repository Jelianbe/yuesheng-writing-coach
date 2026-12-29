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
import '../../services/progressive_diagnosis_guard.dart'
    show ProgressiveDiagnosisFailed;
import '../../services/range_diagnosis_launcher.dart';
import '../../services/range_diagnosis_progress.dart';
import '../../services/range_diagnosis_runner.dart' show RangeRunOutcomeKind;
import '../../services/range_diagnosis_summary.dart';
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

  /// 已从库恢复过横条状态的会话；同会话重复刷新 bootstrap 不重复恢复。
  String? _restoredSessionId;

  /// 正在跑批（有存活任务）的会话：恢复时不能把它误判成「上次中断」。
  String? _liveSessionId;

  /// 发送前分流：返回 true = 这句话已被范围诊断接管，别再发普通消息。
  Future<bool> tryStart(MentionOutcome mention) async {
    final cmd = parseRangeDiagnosisCommand(mention.text);
    if (cmd == null) return false;
    return startDiagnosis(
      mentions: mention.mentions,
      userText: mention.text,
      referencesJson: mention.referencesJson,
      chapterNo: cmd.chapterNo,
    );
  }

  /// 按当前会话或显式 @ 引用起一轮范围诊断（三按钮「整本诊断」调无参跑整本）。
  ///
  /// [chapterNo] 非空 = 用户说了「诊断第N章」且没 @ 章：按书内阅读序定位该章，
  /// 定位不到就给一句告知消费掉（不滑回普通聊天链、不偷偷跑整本）。
  Future<bool> startDiagnosis({
    List<ParsedMention> mentions = const [],
    String? userText,
    String? referencesJson,
    int? chapterNo,
  }) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return false;
    final sessionId = bootstrap.sessionId;
    final db = host.ref.read(appDatabaseProvider);
    final resolved = await _resolveTarget(mentions, sessionId, db, chapterNo);
    if (!host.mounted) return false;
    if (resolved.notice != null) {
      await _persistUserBubbleIfAny(db, sessionId, userText, referencesJson);
      if (!host.mounted) return true;
      host.setInputText('');
      host.ref.read(rangeDiagnosisNoticeProvider.notifier).state =
          RangeDiagnosisNotice(sessionId: sessionId, message: resolved.notice!);
      return true;
    }
    final target = resolved.target;
    if (target == null) return false;

    // 与普通发送一致：user 气泡先落库上屏、输入框立即清空（ADR-C84），再开跑。
    await _persistUserBubbleIfAny(db, sessionId, userText, referencesJson);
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

  Future<void> _persistUserBubbleIfAny(
    AppDatabase db,
    String sessionId,
    String? userText,
    String? referencesJson,
  ) async {
    if (userText == null || userText.trim().isEmpty) return;
    await _persistUserBubble(db, sessionId, userText, referencesJson);
  }

  Future<({_RangeTarget? target, String? notice})> _resolveTarget(
    List<ParsedMention> mentions,
    String sessionId,
    AppDatabase db,
    int? chapterNo,
  ) async {
    ParsedMention? chMention;
    ParsedMention? msMention;
    for (final m in mentions) {
      if (m.refType == 'chapter' && chMention == null) chMention = m;
      if (m.refType == 'manuscript' && msMention == null) msMention = m;
    }
    // 显式 @章 优先于「第N章」文字（用户亲手点的引用最可信）。
    if (chMention != null) {
      final ch = await ChapterRepository(db).getChapter(chMention.refId);
      return (
        target: ch == null
            ? null
            : (manuscriptId: ch.manuscriptId, chapterId: ch.id),
        notice: null,
      );
    }
    final manuscriptId =
        msMention?.refId ?? await _boundManuscriptId(sessionId, db);
    if (manuscriptId == null || manuscriptId.isEmpty) {
      return (target: null, notice: null);
    }
    if (chapterNo == null) {
      return (
        target: (manuscriptId: manuscriptId, chapterId: null),
        notice: null,
      );
    }
    return _resolveChapterNo(db, manuscriptId, chapterNo);
  }

  Future<String?> _boundManuscriptId(String sessionId, AppDatabase db) async {
    final target = await boundChapterTargetFor(
      sessionRepo: SessionRepository(db),
      chapterRepo: ChapterRepository(db),
      referenceRepo: host.ref.read(referenceCapabilityProvider),
      sessionId: sessionId,
    );
    return target.manuscriptId;
  }

  Future<({_RangeTarget? target, String? notice})> _resolveChapterNo(
    AppDatabase db,
    String manuscriptId,
    int chapterNo,
  ) async {
    final chapters = await ChapterRepository(db).listChapters(manuscriptId);
    if (chapterNo > chapters.length) {
      return (
        target: null,
        notice: chapters.isEmpty
            ? '这本书还没有章节，没有开始诊断。'
            : '这本书一共 ${chapters.length} 章，没有第 $chapterNo 章，没有开始诊断。',
      );
    }
    final chapter = chapters[chapterNo - 1];
    if (chapter.content.trim().isEmpty) {
      return (
        target: null,
        notice: '第 $chapterNo 章「${chapter.title}」还没有正文，没有开始诊断。',
      );
    }
    return (
      target: (manuscriptId: manuscriptId, chapterId: chapter.id),
      notice: null,
    );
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
    _liveSessionId = sessionId;
    try {
      final result = await _launcher(db).launch(
        sessionId: sessionId,
        manuscriptId: target.manuscriptId,
        onlyChapterId: target.chapterId,
        askRange: _askRange,
        shouldStop: () => host.ref.read(rangeDiagnosisStopProvider),
        onProgress: (p) {
          if (!host.mounted) return;
          // 会话隔离：跑批中途切去别的会话，不把这一轮进度挂到别的会话横条上。
          final active = host.ref
              .read(sessionBootstrapProvider)
              .valueOrNull
              ?.sessionId;
          if (active != sessionId) return;
          host.ref.read(rangeDiagnosisProgressProvider.notifier).state = p;
          unawaited(_reloadMessages(db, sessionId));
        },
      );
      if (!host.mounted) return;
      _applyNotice(result, sessionId);
    } finally {
      if (_liveSessionId == sessionId) _liveSessionId = null;
      await _reloadMessages(db, sessionId);
      if (host.mounted) {
        final active = host.ref
            .read(sessionBootstrapProvider)
            .valueOrNull
            ?.sessionId;
        if (active == null || active == sessionId) {
          host.ref.read(chatStoreProvider.notifier).setStreaming(false);
        }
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
  ///
  /// 还有一类：某章分片读不出判词（[ProgressiveDiagnosisFailed]）⇒ 把失败真实
  /// 原因与「再说一次诊断从这一章接着试」写进告知条，不让学员以为是自己该补材料。
  void _applyNotice(RangeLaunchResult result, String sessionId) {
    final chat = host.ref.read(chatStoreProvider.notifier);
    final outcome = result.outcome;
    final err = outcome?.error;
    if (outcome != null &&
        outcome.kind == RangeRunOutcomeKind.failed &&
        err is ProgressiveDiagnosisFailed) {
      host.ref.read(rangeDiagnosisProgressProvider.notifier).state = null;
      host.ref
          .read(rangeDiagnosisNoticeProvider.notifier)
          .state = RangeDiagnosisNotice(
        sessionId: sessionId,
        message:
            '第 ${_firstPendingNo(outcome.run)} 章没跑出判词：${err.userMessage}'
            '再说一次「诊断」会从这一章接着试。',
      );
      return;
    }
    switch (result.kind) {
      case RangeLaunchKind.nothingToRun:
        chat.cancelStreaming();
        if (host.mounted) host.setInputText('');
        host.ref
            .read(rangeDiagnosisNoticeProvider.notifier)
            .state = RangeDiagnosisNotice(
          sessionId: sessionId,
          message: kDiagnosisNoSourceNotice(NoSourceReason.noManuscriptBody),
        );
      case RangeLaunchKind.cancelled:
        chat.cancelStreaming();
        host.ref
            .read(rangeDiagnosisNoticeProvider.notifier)
            .state = RangeDiagnosisNotice(
          sessionId: sessionId,
          message: '这一轮没跑，没有落下判词。',
        );
      case RangeLaunchKind.ran:
        break;
    }
  }

  /// 进入 / 切到 [sessionId] 时对齐跑批状态（同会话重复刷新不重复做）。
  ///
  /// · 切会话：清掉上一会话的瞬时横条/告知/停止旗（库里 run 留着）；
  /// · 读 `app_state` 恢复本会话 run；上次停在 `running` 但本机已无存活跑批
  ///   ⇒ 按「中断」降级 `paused` 落盘并告知，再说一次「诊断」可接着跑未完成章。
  Future<void> restoreForSession(String sessionId) async {
    if (_restoredSessionId == sessionId) return;
    _restoredSessionId = sessionId;
    final db = host.ref.read(appDatabaseProvider);
    host.ref.read(rangeDiagnosisProgressProvider.notifier).state = null;
    host.ref.read(rangeDiagnosisNoticeProvider.notifier).state = null;
    host.ref.read(rangeDiagnosisStopProvider.notifier).state = false;
    final store = DiagnosisRunStore(db);
    final RestoredRun? restored;
    if (_liveSessionId == sessionId) {
      // 本会话跑批还活着：只按库重画状态，不判「中断」也不改状态。
      final loaded = await store.load(sessionId);
      restored = loaded == null ? null : (run: loaded, interrupted: false);
    } else {
      restored = await recoverRunForSession(store, sessionId);
    }
    if (restored == null || !host.mounted) return;
    final active = host.ref
        .read(sessionBootstrapProvider)
        .valueOrNull
        ?.sessionId;
    if (active != sessionId) return;
    if (restored.interrupted) {
      host.ref
          .read(rangeDiagnosisNoticeProvider.notifier)
          .state = RangeDiagnosisNotice(
        sessionId: sessionId,
        message: _interruptedNotice(restored.run),
      );
    }
    final summary = await buildRangeDiagnosisSummary(db: db, run: restored.run);
    if (!host.mounted) return;
    host.ref.read(rangeDiagnosisProgressProvider.notifier).state =
        RangeDiagnosisProgress(run: restored.run, summary: summary);
  }

  String _interruptedNotice(DiagnosisRun run) =>
      '上次诊断在第 ${_firstPendingNo(run)} 章中断（已完成 ${run.progressLabel}）；'
      '再说一次「诊断」会接着跑没完成的章。';

  int _firstPendingNo(DiagnosisRun run) {
    final pending = run.pendingChapterIds;
    if (pending.isEmpty) return run.toNo;
    return run.fromNo + run.chapterIds.indexOf(pending.first);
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
