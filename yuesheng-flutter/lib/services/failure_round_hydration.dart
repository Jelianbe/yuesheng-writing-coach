// ─────────────────────────────────────────────────────────────
// FailureRoundHydration — 失败轮水合纯函数（AC4 冷启动）
//
// 边界复位批（2026-12-18）：`hydrateFailedUserIds` 自
// `features/chat/failure_round_scope.dart` **逐字下沉**，零行为变更。
//
// 为什么必须下沉：`providers/chat_store.dart` 在冷启动读库后需要它把
// 持久态失败卡反推为「失败 user 行」集合，而 providers 不得依赖 features
// ⇒ 纯列表判定放 services 层，features 侧 `failure_round_scope.dart`
// 反向 `import` + `export`（既有调用点零改动）。
//
// ⚠️ 只搬「AC4 水合」这一条纯函数。AC1 的清理判据（`locateRoundUserIndex` /
//    `failureRoundBodyIds`）仍留在 features/chat：它们的调用方是对话控制器，
//    没有跨层倒置问题。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/data/database/database.dart' show Message;
import 'package:writingcoach/types/message_types.dart'
    show kDiagnosisFailedType;

/// AC4 冷启动水合：由持久态失败卡反推失败 user 行 id 集合。
///
/// **严格相邻判据**：失败卡紧邻前一条消息必须是 user 行，才纳入该 user 行；
/// 前一条是 assistant / system / 缺省 ⇒ 孤儿卡，不标任何 user 行（db8 形态：
/// userA → assistant 成功 →（旧 user 行已删）→ 孤儿卡，不得把 userA 误标失败）。
Set<String> hydrateFailedUserIds(List<Message> messages) {
  final failed = <String>{};
  for (var i = 0; i < messages.length; i++) {
    final m = messages[i];
    if (m.messageType != kDiagnosisFailedType) continue;
    if (i == 0) continue; // 孤儿：无前置消息
    final prev = messages[i - 1];
    if (prev.role == 'user') failed.add(prev.id);
  }
  return failed;
}
