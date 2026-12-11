// ─────────────────────────────────────────────────────────────
// diagnosis_card_support — 诊断卡共享 helper（C1-4 第 2 批下沉）
//
// 从 diagnosis_card.dart 下沉：详情块（B 片）与标签 chip 族（C 片）
// 共用的严重度配色映射与标签文案真源。本批只位移，不改行为 / 文案 /
// 判据 / 钉值；下沉后原私有成员改为公开，签名与返回值逐字不变。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/diagnosis_style.dart';

/// 严重度 → 矿物色 + 文字色
// C1-4 第 2 批下沉，原私有
class SeverityConfig {
  final Color bgColor;
  final Color textColor;
  const SeverityConfig(this.bgColor, this.textColor);
}

/// 严重度 → 配色（委托唯一真源 `config/diagnosis_style.dart`：
/// 详情面板与症候卡共用一套矿物色，未知 key 回退 L1 语义不变）。
// C1-4 第 2 批下沉，原私有
SeverityConfig severityConfigFor(AppPalette p, String s) {
  final accent = severityAccent(p, s);
  return SeverityConfig(accent.bg, accent.accent);
}

/// 卡片默认文案（不用 record 类型：字段访问不能出现在 const 表达式中）
// C1-4 第 2 批下沉，原私有
class CardText {
  static const String headerTitle = '本次诊断';
  static const String problemSuffix = ' 个问题';
  static const String evidenceLabel = '证据：';

  /// 症候教学解释行标签（批次 N10）。
  static const String whyLabel = '为什么：';
  static const String rewriteTitle = '改写建议';
  static const String emptyHint = '本次未发现显著问题';
  static const String noEvidence = '（无证据列表）';

  // ── W-49 / T-20261105-03：诊断话语标签 ──
  // 三条口径（不可违反）：① 与 whyLabel / evidenceLabel / 「归因」两两不同，否则学员分不清语义；
  // ② 不得硬编码在 widget 里；③ 皆有对应断言（C5：两两 isNot）。
  static const String readerImpactLabel = '预计效果：';
  static const String rootCauseLabel = '根因';
  static const String feedbackSummaryLabel = '本轮小结';

  // ── T-20261021-01：干预价值徽标 + 形态行标签 ──
  // 同族口径：与上述标签及「暂时无法判断」徽标两两不同（C5 断言）。
  static const String formLabel = '形态：';

  /// T-20261105-03：下一步重点行标签（与上述标签两两不同，C5 断言同族）。
  static const String nextFocusLabel = '下一步重点：';
  static const String roleLabel = '作用：'; // T-20261110-12：R5 裁前缀型 · C5 同族断言
  const CardText._();
}

/// 预计效果行标签公开真源：详情面板等外部 widget 复用，避免字面量双写漂移。
const String kReaderImpactLabel = CardText.readerImpactLabel;

/// 判据标签（设计稿 §4.2「[违背意图][显著]」）公开真源。
///
/// 2026-12-08 补：DTO 缺这两个字段时条目只剩档位，读者看不到"为什么进这一档"。
const String kTagIntentAgainst = '违背意图';
const String kTagVisibilityPronounced = '显著';

/// 根因 / 本轮小结 / 下一步重点标签公开真源（同上：外部 widget 复用，禁止新写字面量）。
const String kRootCauseLabel = CardText.rootCauseLabel;
const String kFeedbackSummaryLabel = CardText.feedbackSummaryLabel;
const String kNextFocusLabel = CardText.nextFocusLabel;
