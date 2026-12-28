// ─────────────────────────────────────────────────────────────
// chat_range_diagnosis_controller — 把「诊断」这句话接到范围诊断上
//
// 位置选择：挂在 `ChatTeachingController.handleSend` 的唯一漏斗上（`rangeDiagnosisTaker`），
// 不去改 `onSendOverride`——那条路一改会把快问快答通道和新手模式一起关掉。
//
// 三条纪律：
//   1. **只接管整句命令**（`isRangeDiagnosisCommand`），不抢「这段诊断说得对吗」；
//   2. **没有书就当没看见**：会话主引用不是稿件 ⇒ 返回 false，原路走普通聊天；
//   3. **跑完不装成已读完全书**：进度只由 `run.progressLabel` 给，卡面不另算。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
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

/// 范围诊断在聊天页的前台动作。
class ChatRangeDiagnosisController {
  final ChatPageHost host;

  ChatRangeDiagnosisController(this.host);

  /// 发送前分流：返回 true = 这句话已被范围诊断接管，别再发普通消息。
  Future<bool> tryStart(String text) async {
    if (!isRangeDiagnosisCommand(text)) return false;
    return startDiagnosis();
  }

  /// 直接按当前会话主引用起一轮范围诊断（三按钮「整本诊断」入口），
  /// 不经过命令词判断；无书/无正文由 launcher 前置拦截并落提示条。
  Future<bool> startDiagnosis() async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return false;
    final sessionId = bootstrap.sessionId;
    final db = host.ref.read(appDatabaseProvider);

    final target = await boundChapterTargetFor(
      sessionRepo: SessionRepository(db),
      chapterRepo: ChapterRepository(db),
      referenceRepo: host.ref.read(referenceCapabilityProvider),
      sessionId: sessionId,
    );
    final manuscriptId = target.manuscriptId;
    if (manuscriptId == null || manuscriptId.isEmpty) return false;

    host.ref
        .read(chatStoreProvider.notifier)
        .setStreaming(true, stageLabel: '正在准备范围诊断…');
    host.ref.read(rangeDiagnosisStopProvider.notifier).state = false;
    host.ref.read(rangeDiagnosisProgressProvider.notifier).state = null;
    host.ref.read(rangeDiagnosisNoticeProvider.notifier).state = null;
    try {
      final result = await _launcher(db).launch(
        sessionId: sessionId,
        manuscriptId: manuscriptId,
        askRange: _askRange,
        shouldStop: () => host.ref.read(rangeDiagnosisStopProvider),
        onProgress: (p) =>
            host.ref.read(rangeDiagnosisProgressProvider.notifier).state = p,
      );
      if (!host.mounted) return true;
      _applyNotice(result.kind);
    } finally {
      if (host.mounted) {
        host.ref.read(chatStoreProvider.notifier).setStreaming(false);
      }
    }
    return true;
  }

  /// 按启动结局置告知文案（空书 / 取消两类不落判词；ran 不提示）。
  void _applyNotice(RangeLaunchKind kind) {
    final chat = host.ref.read(chatStoreProvider.notifier);
    switch (kind) {
      case RangeLaunchKind.nothingToRun:
        chat.cancelStreaming();
        host.setInputText('');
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
