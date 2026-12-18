// ─────────────────────────────────────────────────────────────
// ProficiencyParser — 写作水平本地解析（纯函数 + 词表单一真源）
//
// 边界复位批（2026-12-18）：自 `features/onboarding/novice_mode_guide.dart`
// **逐字下沉**，零行为变更。
//
// 为什么必须下沉：`services/prompt_assembly_service.dart` /
// `services/skill_load_context_builder.dart` 需要 `matchProficiencyNameOrNull`
// 取本轮自述档位信号，而 services 不得依赖 features ⇒ 词表与解析函数放
// services 层，onboarding 反向 `import` + `export`（既有 import 点零改动）。
//
// 词表与解析逻辑仍是**单一真源**（不在 features 侧另建第二份关键词表）。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/types/teaching_types.dart' show ProficiencyLevel;

/// 写作水平解析（未命中任一档 → beginner 兜底）
///
/// ★ 2026-10-04 扩表：首条消息已改成只问「你之前有写作基础吗？」，
/// 学员最可能的回答是「没有 / 没写过 / 零基础」这类**否定式**，
/// 原词表全是肯定式信号（完整作品/长篇/老手…）⇒ 否定回答
/// 会掉到 beginner 兜底——beginner 恰好是对的，但那是**碰巧对**：
/// 若学员答「有点基础但没写过完整小说」，原表会误判 beginner。
/// 故补两组：先判否定（明确零基础），再判肯定。
/// 水平档位 → 触发信号词表（**顺序即优先级**：从上到下第一个命中即返回）。
///
/// ★ 2026-10-04 表驱动化（原为 5 个串联 `if (_containsAny(...))` 分支，
/// 66 行超 R-019 上限 50）。改动等价、但把「档位顺序」这件易错的事
/// 从代码结构变成**数据顺序**——2026-10-04 本批就踩过一次：
/// intermediate 档被新加的 '写过' 抢在前面 ⇒ 该档变死代码。
///
/// **调整档位时只改本表顺序，不要在解析函数里加分支**：
/// 更具体的档位必须排在更宽泛的之前（如 intermediate 早于 elementary）。
const List<(ProficiencyLevel, List<String>)> _kProficiencyCascade = [
  // ① 明确否定 / 零基础 —— 必须最先判：否则「没写过但有点基础」会被
  //    下面的 '有基础' / '写过' 抓走（学员说的是"没写过完整小说"）。
  (
    ProficiencyLevel.beginner,
    [
      '没有基础',
      '没基础',
      '零基础',
      '没写过',
      '没有写过',
      '没写过东西',
      '从零',
      '完全没',
      '一点没',
      '没碰过',
      '没开始',
    ],
  ),
  // ② 已发表/长篇 —— 最具体的一档。
  (
    ProficiencyLevel.advanced,
    ['完整作品', '有作品', '长篇', '老手', '熟练', '能写完整场景', '出版'],
  ),
  // ③ 写到一半 / 中篇 —— 必须早于 ④（'写过' 属 ④ 组，否则此档变死代码）。
  (
    ProficiencyLevel.intermediate,
    ['完整场景', '完整章节', '中篇', '能写场景', '写到一半', '卡在中段'],
  ),
  // ④ 片段级/ 自认勉强。
  (
    ProficiencyLevel.elementary,
    ['写过一些', '写过片段', '片段', '短篇', '勉强', '半懂不懂', '写不出来', '有点基础', '有一些基础', '基础还行'],
  ),
  // ⑤ 有基础但无量化词（回答含糊但确有基础）—— 最宽的一组。
  (ProficiencyLevel.elementary, ['有基础', '写过', '发表过', '投稿过']),
];

/// 写作水平解析：表驱动级联，未命中任一档 → beginner 兜底。
///
/// 词表设计见 [_kProficiencyCascade] 的说明（含两处顺序陷阱）。
ProficiencyLevel parseProficiency(String text) {
  for (final (level, keys) in _kProficiencyCascade) {
    if (_containsAny(text, keys)) return level;
  }
  return ProficiencyLevel.beginner;
}

/// 命中任一档位关键词时返回档名（`beginner / elementary / intermediate /
/// advanced`）；未命中返回 null。
///
/// 与 [parseProficiency] 的区别：本函数**不做 beginner 兜底**——未命中 ≠
/// beginner，null 表示「不知道」。供装配管道取本轮自述档位信号使用，
/// 词表仍复用 [_kProficiencyCascade]，不自建第二份关键词表。
String? matchProficiencyNameOrNull(String text) {
  for (final (level, keys) in _kProficiencyCascade) {
    if (_containsAny(text, keys)) return level.value;
  }
  return null;
}

bool _containsAny(String text, List<String> keywords) {
  for (final k in keywords) {
    if (text.contains(k)) return true;
  }
  return false;
}
