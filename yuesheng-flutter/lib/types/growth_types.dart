// ─────────────────────────────────────────────────────────────
// growth_types — 成长域纯数据类型（types 层）
//
// 2026-12-22 T-20261222-01（小口子批）：AbilityScore 原住
// lib/services/growth_service.dart。types/display_types.dart 的 EvaluationData
// 需要它，而 types→services 是反向边（ADR-0026 基线违例）⇒ 纯数据类下沉
// types 层；growth_service.dart 以 export 保留旧读点（声明真源仅此一处）。
// ─────────────────────────────────────────────────────────────

import 'teaching_types.dart';

/// 能力维度评分（复刻 RN AbilityScore，score 0-100）
class AbilityScore {
  final String dimension;
  final int score;
  final Trend trend;
  final String description;

  const AbilityScore({
    required this.dimension,
    required this.score,
    required this.trend,
    required this.description,
  });
}
