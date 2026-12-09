// ─────────────────────────────────────────────────────────────
// failure_round_scope — 失败轮范围判定（AC1 重试收口 / AC4 重启水合）
//
// 【为什么独立成模块】
//   R-019 行数硬约束：chat_messages_controller / message_list / message_bubble
//   均已是存量超限或接近上限文件，变胖容差 0 行。「本轮 user 行定位、后续
//   失败卡 / 半截行圈定、失败态反推」这类纯列表判定放本模块，控制器与
//   widget 只调纯函数，不内联扫表逻辑。
//
// 【轮次形态（时间序）】
//   user 行 →（可选：assistant 半截 truncated / diagnosis_failed 失败卡）
//   → 下一条 user 行 …
//   失败卡与其 user 行**不保证相邻**：旧版重试时只删 user 行、卡留下 ⇒
//   卡成孤儿（db8 row15 形态）。本模块两套判据口径不同，不可混用：
//     · AC1 清理：按「本轮 user 行 → 下一条 user 行之前」圈定，删卡删 user
//       行在同一段流程完成，保证新产生的卡不再成孤儿。
//     · AC4 水合：严格相邻——仅当失败卡紧邻前一条就是 user 行，才把该 user
//       行标失败；不满足即视为孤儿卡，**宁可少标，不可错标**。
// ─────────────────────────────────────────────────────────────

import '../../data/database/database.dart';

/// 诊断失败卡片的消息类型（与 message_card_service 落库口径一致）。
const String kDiagnosisFailedType = 'diagnosis_failed';

/// 一轮失败态需要随重试一并收口的行：失败卡 + 断流半截 assistant 行。
bool _isFailureRoundBody(Message m) =>
    m.messageType == kDiagnosisFailedType || m.truncated != 0;

/// 定位 [anchorId] 所属轮次的 user 行索引。
///
/// 锚点可能是：失败 user 行本身、半截 assistant 行、失败卡行。
/// 向前回溯到最近一条 user 行；找不到返回 null（调用方不得发起重发）。
int? locateRoundUserIndex(List<Message> messages, String anchorId) {
  final anchor = messages.indexWhere((m) => m.id == anchorId);
  if (anchor < 0) return null;
  for (var i = anchor; i >= 0; i--) {
    if (messages[i].role == 'user') return i;
  }
  return null;
}

/// 圈定本轮要随重试收口的行 id（AC1）。
///
/// 范围 = 定位到的 user 行之后、下一条 user 行之前的失败卡 / 半截行；
/// user 行本身由调用方删除后重发。只圈本轮，跨轮的成功行 / 卡不在范围内。
List<String> failureRoundBodyIds(List<Message> messages, String anchorId) {
  final userIndex = locateRoundUserIndex(messages, anchorId);
  if (userIndex == null) return const [];
  final ids = <String>[];
  for (var i = userIndex + 1; i < messages.length; i++) {
    if (messages[i].role == 'user') break; // 进入下一轮，停止收口
    if (_isFailureRoundBody(messages[i])) ids.add(messages[i].id);
  }
  return ids;
}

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
