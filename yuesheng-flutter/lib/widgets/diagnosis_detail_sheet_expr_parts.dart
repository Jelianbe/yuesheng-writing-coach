// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet 表达层与建议段（症候 / 建议 / 证据引文）
//
// 从 `diagnosis_detail_sheet.dart` 拆出（R-019 文件级 ≤300 行）。
// 症候配色走 `config/diagnosis_style.dart` 的矿物色真源（与流内诊断卡同源）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../config/teaching_labels.dart';
import '../services/learner_text_scrubber.dart';
import '../services/payloads/diagnosis_summary_card_payload.dart';
import '../services/message_card_service.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card.dart';
import 'diagnosis_detail_sheet_parts.dart';

/// 表达层：症候列表（严重度色点 + 矿物色徽章）。
Widget detailExprSection(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      detailSectionTitle(
        context,
        kLayerExpr,
        kLayerExprNote,
        accent: sectionBarColor(context.palette),
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final syndrome in payload.syndromes)
        _syndromeItem(context, syndrome),
    ],
  );
}

/// 症候条目：**与剧情层观察条目共用同一骨架**（左侧 2px 档位色条 + 8px 内缩）。
///
/// ★ 2026-12-08 真机实测补（T-20261208-11）：此前症候只有 padding、没有左侧色条，
///   同一面板上下两段的条目左边界差 8px、一段有引导条一段没有，看起来是"两套排版"。
Widget _syndromeItem(BuildContext context, DiagnosisSyndromeCard syndrome) {
  final accent = severityAccent(context.palette, syndrome.severity);
  return Container(
    decoration: BoxDecoration(border: entryAccentBorder(accent.accent)),
    padding: const EdgeInsets.only(left: kEntryBarInset, bottom: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: accent.accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              syndrome.name,
              style: context.text.subBody.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: accent.accent,
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            _SeverityBadge(severity: syndrome.severity, accent: accent),
          ],
        ),
        if (syndrome.evidence.isNotEmpty)
          evidenceColumn(
            context,
            syndrome.evidence,
            syndrome.unverifiedEvidence,
          ),
        if ((syndrome.readerImpact ?? '').isNotEmpty)
          Text(
            '$kReaderImpactLabel${syndrome.readerImpact}',
            style: context.text.caption.copyWith(
              color: context.palette.textSecondary,
            ),
          ),
      ],
    ),
  );
}

/// 严重度徽章（L1/L2/L3 各取矿物色，未知回退 L1）。
class _SeverityBadge extends StatelessWidget {
  final String severity;
  final DiagnosisAccent accent;

  const _SeverityBadge({required this.severity, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: accent.bg,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        // F8：严重度合并为单 pill；2026-12-31 真机复验抓到 pill 仍带裸 L 档
        // （`L2 · 中等`）⇒ 学员可见层只留中文档，词取单一真源 kSeverityLabels。
        severityLabel(severity),
        style: context.text.microCaption.copyWith(
          fontWeight: FontWeight.w600,
          color: accent.accent.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

/// 证据引文（F5：2px 主色浅竖线 + 弱化色，与现象句拉开层级）。
///
/// 竖线用独立 2px `Container` 而非 `Border`：条目骨架测试按「2px 左边框」
/// 识别引导条，引文若也用 Border 会污染骨架计数。
Widget evidenceColumn(
  BuildContext context,
  List<String> evidence,
  List<String> unverified,
) {
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 2,
        color: context.palette.primary.withValues(alpha: 0.3),
      ),
      const SizedBox(width: AppSpacing.xs),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final quote in evidence)
              // T-20261215-02 · B 方案：未核引文标灰（textTertiary）+ 标注「未在正文核实」；
              // 未测 / 旧行 unverified 为空 ⇒ 显示同现状（textSecondary）。
              Text(
                unverified.contains(quote) ? '“$quote” 未在正文核实' : '“$quote”',
                style: context.text.caption.copyWith(
                  color: unverified.contains(quote)
                      ? context.palette.textTertiary
                      : context.palette.textSecondary,
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// 建议段：整段浅底卡片（与两层标题同级，不再是尾注）。
Widget detailAdviceSection(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
) {
  final advice = payload.advice?.trim();
  // 2026-12-31 真机复验：nextFocus 是模型自由文本，实测带 P 码上屏（「（P002）」）
  // ⇒ 渲染前走学员口径清洗（与练习项 goals 同一真源）。
  final nextFocus = scrubLearnerText(payload.nextFocus?.trim() ?? '');
  return Container(
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      color: context.palette.primarySoft,
      borderRadius: BorderRadius.circular(AppRadius.md),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(kAdviceTitle, style: context.text.title),
        if (nextFocus.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text('$kNextFocusLabel$nextFocus', style: context.text.caption),
        ],
        if (advice != null && advice.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(advice, style: context.text.subBody),
          const SizedBox(height: AppSpacing.xs),
          Text(kAdviceFooter, style: context.text.caption),
        ],
      ],
    ),
  );
}
