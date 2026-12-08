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
import '../services/diagnosis_summary_card_payload.dart';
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
        accent: context.palette.l2Text,
      ),
      const SizedBox(height: AppSpacing.sm),
      for (final syndrome in payload.syndromes)
        _syndromeItem(context, syndrome),
    ],
  );
}

Widget _syndromeItem(BuildContext context, DiagnosisSyndromeCard syndrome) {
  final accent = severityAccent(context.palette, syndrome.severity);
  return Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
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
          evidenceColumn(context, syndrome.evidence),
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
        severity,
        style: context.text.microCaption.copyWith(
          fontWeight: FontWeight.w600,
          color: accent.accent.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

/// 证据引文（斜体 + 弱化色，与现象句拉开层级）。
Widget evidenceColumn(BuildContext context, List<String> evidence) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final quote in evidence)
        Text(
          '“$quote”',
          style: context.text.caption.copyWith(fontStyle: FontStyle.italic),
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
  final nextFocus = payload.nextFocus?.trim();
  return Container(
    padding: const EdgeInsets.all(AppSpacing.md),
    decoration: BoxDecoration(
      color: context.palette.paper,
      borderRadius: BorderRadius.circular(AppRadius.md),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(kAdviceTitle, style: context.text.title),
        if (nextFocus != null && nextFocus.isNotEmpty) ...[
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
