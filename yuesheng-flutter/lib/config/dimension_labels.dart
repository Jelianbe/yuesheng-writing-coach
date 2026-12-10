// ─────────────────────────────────────────────────────────────
// dimension_labels — 剧情层条目首行的维度中文名（唯一真源）
//
// 来源：`lib/services/agent_skills.dart:133-141` 九维观察维度表，逐字搬运。
// 用途：诊断详情面板剧情层条目首行（F1，2026-12-10 舰长重裁：推翻
//   2026-12-06「默认态不出现九维中文名」裁定的剧情层部分）。
// 纪律：
//   · 模型自填的 `dimension_name` 只落库、不上屏；
//   · 改字只在本文件一处改，与 `agent_skills.dart` 九维表须逐字一致；
//   · 本表是纯 UI 标签，不进 prompt 注入面，不影响 pins / 门禁 18。
// ─────────────────────────────────────────────────────────────

/// 九维 id → 用户可见维度名（键与 `kEditorDimensions` 一一对应）。
const Map<String, String> kDimensionLabels = {
  'character_agency': '角色主动性',
  'character_depth': '角色立体度',
  'pacing_control': '节奏控制',
  'conflict_dynamics': '冲突动态',
  'narrative_turn': '转折处理',
  'theme_expression': '主题表达',
  'plot_mechanics': '情节机制',
  'world_consistency': '世界一致性',
  'dialogue_dynamics': '对话动态',
};
