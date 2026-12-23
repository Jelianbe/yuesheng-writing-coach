// ─────────────────────────────────────────────────────────────
// SyndromeRecurrence — 同类症候复发聚合结果 DTO
//
// 由 services/syndrome_recurrence.dart 按 T-20261222-01 降层拆出：
// 类型留 types/，跨会话聚合查询与严重度对比文案落
// data/repositories/syndrome_recurrence_query.dart（共享查询）。
//
// 语义（延续批次65 B62h，对齐 V1.0 原则4 / V1.1 建议6）：
//   数据源 active_problem：UNIQUE(session_id, syndrome_id) 保证同一会话内
//   同症候仅一条，跨会话多条构成「出现」序列。否定诊断（rejected）不参与。
//   按 created_at 时间序判定「再犯」：某条记录之前存在一条已好转（resolved）
//   记录，则该次出现计为一次复发。复发率 = 再犯 / max(出现-1, 1)。
// ─────────────────────────────────────────────────────────────

/// 同类症候复发统计：同一种症候「出现→好转→再犯」聚合
class SyndromeRecurrence {
  final String syndromeId;
  final String syndromeName;

  /// 出现次数（跨会话 active_problem 记录数）
  final int occurrences;

  /// 好转次数（status = resolved）
  final int recovered;

  /// 再犯次数（好转后再次出现）
  final int recurrences;

  /// 复发率 = recurrences / max(occurrences - 1, 1)，0-1
  final double rate;

  /// E-1：上一次出现时的严重度（L1/L2/L3）。
  ///
  /// 仅出现过一次（无历史基准）时为 null —— 调用方据此判断
  /// 「能否做上次/这次对比」，避免编造对比数据。
  final String? previousSeverity;

  /// E-1：末条记录（当前最新一次出现）的严重度（L1/L2/L3）。
  ///
  /// 与评估面板的当前严重度同表同字段（active_problem.severity），P0-3 用于成长页复述复诊行。
  final String? currentSeverity;

  const SyndromeRecurrence({
    required this.syndromeId,
    required this.syndromeName,
    required this.occurrences,
    required this.recovered,
    required this.recurrences,
    required this.rate,
    this.previousSeverity,
    this.currentSeverity,
  });
}
