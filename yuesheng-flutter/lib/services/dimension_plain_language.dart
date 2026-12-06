// ─────────────────────────────────────────────────────────────
// dimension_plain_language — 维度 key → 默认态通俗说法
//
// 只做术语翻译：把 9 个观察维度换成不带行话的一句话，供详情面板默认态
// 展示。不承载任何判定、不改变三档归类、不影响 prompt。
//
// 键集合必须与 editor_validator.kEditorDimensions 一一对应（测试守护）；
// 未知维度给中性兜底，绝不回显英文 key。
//
// ⚠️ 文案为 2026-12-06 施工稿，标注「待舰长过目」，未过目前不得引入其他文件。
// ─────────────────────────────────────────────────────────────

/// 未知维度兜底（不含英文、不含维度中文名）。
const String kDimensionPlainFallback = '剧情观察';

/// 维度 key → 通俗说法。
String dimensionPlainLanguage(String dimension) => switch (dimension) {
  'character_agency' => '人物有没有自己拿主意',
  'character_depth' => '人物像不像活人、有没有矛盾面',
  'pacing_control' => '读起来是快是慢、信息给得顺不顺',
  'conflict_dynamics' => '冲突够不够劲、有没有升级',
  'narrative_turn' => '转折之前有没有铺垫',
  'theme_expression' => '想说的意思有没有演出来',
  'plot_mechanics' => '事情靠人物选择推进，还是靠巧合',
  'world_consistency' => '设定前后对不对得上',
  'dialogue_dynamics' => '对话有没有推动故事、显出人物',
  _ => kDimensionPlainFallback,
};
