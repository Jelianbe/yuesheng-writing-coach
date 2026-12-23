// ─────────────────────────────────────────────────────────────
// adopt_suggestion_launcher — 建议采纳动作统一入口（批次5 5.1）
//
// 收敛「采纳建议到章节」动作（AdoptSuggestionSheet.show + 采纳后
// 刷新），写作页 / 未来聊天页共用同一路径，防两套实现漂移。
//
// 2026-12-22 T-20261222-01（小口子批）：原 lib/services/suggestion_adoption_service.dart。
// 服务层 import widgets 属 services→widgets 反向边（ADR-0026 基线违例）；本入口唯一调用方
// 是写作页（features/writing），本质是 UI 动作入口 ⇒ 整函数原样迁入 widgets 层，
// 函数名与签名不变（行为零变更）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import 'adopt_suggestion_sheet.dart';

/// 打开「采纳建议」弹窗并等待用户完成采纳/撤销。
///
/// [chapterId] 采纳目标章节；[suggestion] 建议原文；[onAdopted]
/// 采纳/撤销成功后由调用方刷新章节内容（写作页刷新 store + 编辑器）。
/// [messageId] 触发本次采纳的教练消息 id（ADR-C133 子任务B：透传到
/// 数据层，使采纳链路 diff 与自主修改可区分；拿不到传 null，落 payload.source=adopt）。
void adoptSuggestionToChapter(
  BuildContext context, {
  required String chapterId,
  required String suggestion,
  String? messageId,
  required Future<void> Function() onAdopted,
}) {
  AdoptSuggestionSheet.show(
    context,
    chapterId: chapterId,
    suggestion: suggestion,
    messageId: messageId,
    onAdopted: onAdopted,
  );
}
