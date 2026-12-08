// ─────────────────────────────────────────────────────────────
// diagnosis_style — 诊断展示的语义配色（三档观察 + 三级严重度）
//
// 背景：诊断详情面板与摘要卡曾把三档、三级全部画成同一个
// `AppColors.primarySoft`（裸静态色），三档芯片彼此不可辨、暗色主题不翻。
// 本文件把「语义 → 颜色」收敛成唯一映射，全部取 [AppPalette]（随主题翻）：
//   · 三档：需要留意 = 矿物黄（提示，不是判决）、值得保留 = 竹青主色、风格特征 = 中性
//   · 严重度：L1/L2/L3 = 竹青淡 / 矿物黄 / 矿物红（与流内 `DiagnosisCard` 同源）
// 消费方：`diagnosis_detail_sheet.dart`、`diagnosis_observation_item.dart`、
// `diagnosis_summary_card.dart`、`diagnosis_card.dart`。
//
// ★ 2026-12-08：颜色语义收敛为「只表示严重度/档位」，层的区分交给排版
//   （见文件末尾「一条颜色，一个语义」）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import 'app_palette.dart';

/// 一个诊断语义元素的双色：accent 用于色点 / 色条 / 文字，bg 用于浅底。
@immutable
class DiagnosisAccent {
  final Color accent;
  final Color bg;

  const DiagnosisAccent(this.accent, this.bg);
}

/// 零计数档位整体降透明的系数（空档位不再与有内容的档位同亮度）。
const double kTierMutedAlpha = 0.45;

/// 观察三档 → 配色（`watch` / `keep` / `style`，未知回退中性）。
///
/// 「需要留意」用矿物黄而非红：三档是呈现语义，不是判决（设计稿 §4.3）。
DiagnosisAccent observationTierAccent(AppPalette p, String tier) =>
    switch (tier) {
      'watch' => DiagnosisAccent(p.l2Text, p.l2),
      'keep' => DiagnosisAccent(p.primary, p.primarySoft),
      _ => DiagnosisAccent(p.textTertiary, p.paper),
    };

/// 症候严重度 → 配色（L1 竹青淡 / L2 矿物黄 / L3 矿物红，未知回退 L1）。
///
/// 与 `DiagnosisCard._severityConfigFor` 同源（后者已改为委托本函数）。
DiagnosisAccent severityAccent(AppPalette p, String severity) =>
    switch (severity) {
      'L2' => DiagnosisAccent(p.l2Text, p.l2),
      'L3' => DiagnosisAccent(p.l3Text, p.l3),
      _ => DiagnosisAccent(p.primary, p.l1),
    };

// ─────────────────────────────────────────────────────────────
// 一条颜色，一个语义（2026-12-08 真机实测后收敛，T-20261208-12）
//
// 上一版让「分区条按层取色」（剧情层 primary 绿 / 表达层 l2Text 棕），而「分组色点、
// 严重度徽章按档位取色」（L1 也是绿、L2 也是黄）⇒ 同一屏上绿色同时表示「剧情层」
// 与「L1」，读者无从判断色点指向层还是档位。
// 收敛口径：**颜色只承担严重度/档位一个语义**；层的区分只由排版承担
// （字号、字重、分区之间 1px 分隔线）。因此分区条两段同色同形，取中性深墨。
// ─────────────────────────────────────────────────────────────

/// 分区标题前的 3px 色条颜色：两段（剧情层 / 表达层）**必须同色同形**。
Color sectionBarColor(AppPalette p) => p.textInk;

/// 条目左侧档位色条的宽度（剧情层观察条目与表达层症候条目共用）。
const double kEntryBarWidth = 2;

/// 条目左侧档位色条的透明度（弱于分组色点，避免与标题争视觉）。
const double kEntryBarAlpha = 0.35;

/// 条目左侧档位色条（两层条目**共用同一个骨架**，T-20261208-11）。
BoxBorder entryAccentBorder(Color accent) => Border(
  left: BorderSide(
    color: accent.withValues(alpha: kEntryBarAlpha),
    width: kEntryBarWidth,
  ),
);

/// 条目内容相对色条的左内边距（两层共用）。
const double kEntryBarInset = 8;
