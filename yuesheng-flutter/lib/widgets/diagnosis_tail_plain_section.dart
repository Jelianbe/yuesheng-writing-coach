// ─────────────────────────────────────────────────────────────
// DiagnosisTailPlainSection — 详情面板轮次级纯文本段（批 1）
//
// 根因 / 本轮小结 / 下一步重点；标签复用诊断卡同族公开常量（kRootCauseLabel /
// kFeedbackSummaryLabel / kNextFocusLabel），本文件不新写字面量。无内容 ⇒ S0
// 整体不渲染（与 DiscoveryFoldedSection 同款空态范式）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card.dart';

class DiagnosisTailPlainSection extends StatelessWidget {
  final String? rootCauseAnalysis;
  final String? feedbackSummary;
  final String? nextFocus;

  const DiagnosisTailPlainSection({
    super.key,
    this.rootCauseAnalysis,
    this.feedbackSummary,
    this.nextFocus,
  });

  bool get hasContent =>
      (rootCauseAnalysis ?? '').trim().isNotEmpty ||
      (feedbackSummary ?? '').trim().isNotEmpty ||
      (nextFocus ?? '').trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (!hasContent) return const SizedBox.shrink();
    final rootCause = _trimmed(rootCauseAnalysis, 200);
    final feedback = _trimmed(feedbackSummary, 200);
    final nextFocusText = _trimmed(nextFocus, 160);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rootCause != null) ...[
          _plainLabel(context, kRootCauseLabel),
          Text(rootCause, style: context.text.caption),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (feedback != null) ...[
          _plainLabel(context, kFeedbackSummaryLabel),
          Text(feedback, style: context.text.caption),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (nextFocusText != null)
          Text('$kNextFocusLabel$nextFocusText', style: context.text.caption),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  String? _trimmed(String? raw, int limit) {
    final t = raw?.trim();
    if (t == null || t.isEmpty) return null;
    return t.length <= limit ? t : '${t.substring(0, limit)}…';
  }

  Widget _plainLabel(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: context.palette.textDeep,
        ),
      ),
    );
  }
}
