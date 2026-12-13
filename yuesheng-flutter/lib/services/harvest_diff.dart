// ─────────────────────────────────────────────────────────────
// 收口卡「对比节」计数模型（HarvestDiff）
//
// 从 message_card_service.dart 抽出（R-019 文件级预算：该文件已 >500 行，
// 本批加键会超容差；按「真抽」而非「凑行」处理，由 message_card_service
// 反向 export 保持调用方 import 不变）。行为与抽出前逐字一致。
// ─────────────────────────────────────────────────────────────

/// 症候集对比（与同章上一次诊断）——只计数不评价。
///
/// AC2②（2026-12-13）：原单一 `removed` 把两件不同的事混成一个数——「本轮模型/
/// 流程显式解除」与「本轮只是没复报」。二者对学员含义完全不同（前者是结论，
/// 后者是缺席），混计会让卡面「消失 N」虚高 ⇒ 拆 [confirmedRemoved]（显式解除，
/// 卡面取这个）与 [notRepeated]（未复报，本批只落数据、不出 UI，预留）。
class HarvestDiff {
  final int added;

  /// 显式解除：上一轮报过、本轮消失，且该症候在症候行上已 `resolved`
  /// （写入入口唯一 = resolveSyndromesBatch）。
  final int confirmedRemoved;

  /// 未复报：上一轮报过、本轮消失，但症候行仍 `active`（只是这轮没说）。
  /// **本批不出 UI**，仅随 payload 落库，供后续口径与审计。
  final int notRepeated;

  final int recurring;

  const HarvestDiff({
    required this.added,
    required this.confirmedRemoved,
    this.notRepeated = 0,
    required this.recurring,
  });

  /// 旧卡兼容：历史消息里只有 `removed`（拆键前的 payload）⇒ 计入
  /// [confirmedRemoved]，使老卡面数字与拆键前逐字一致（不回写成 0）。
  factory HarvestDiff.fromJson(Map<String, dynamic> json) => HarvestDiff(
    added: (json['added'] as num?)?.toInt() ?? 0,
    confirmedRemoved:
        ((json['confirmed_removed'] ?? json['removed']) as num?)?.toInt() ?? 0,
    notRepeated: (json['not_repeated'] as num?)?.toInt() ?? 0,
    recurring: (json['recurring'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'added': added,
    'confirmed_removed': confirmedRemoved,
    'not_repeated': notRepeated,
    'recurring': recurring,
  };
}
