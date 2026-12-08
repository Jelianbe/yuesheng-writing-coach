// ─────────────────────────────────────────────────────────────
// DiagnosisObservationItem — 剧情层单条观察（模型现象 + 术语可选展开）
//
// 默认态直接展示诊断模型按实际文本生成的现象描述，不套维度名、不做固定
// 文案映射；点行尾「术语」才展开维度中文名与 key。展开态纯本地状态，不重新取数。
//
// 维度只是内部评估坐标，不承担默认表达：表达层交还给模型自己写。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../services/diagnosis_summary_card_payload.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card.dart';

/// 术语展开落点 Key（稳定标识，供测试点按；与文案分置）。
Key dimensionTermToggleKey(String dimension) =>
    ValueKey('dimension-term-toggle-$dimension');

class DiagnosisObservationItem extends StatefulWidget {
  final DiagnosisObservationCard item;

  const DiagnosisObservationItem({super.key, required this.item});

  @override
  State<DiagnosisObservationItem> createState() =>
      _DiagnosisObservationItemState();
}

class _DiagnosisObservationItemState extends State<DiagnosisObservationItem> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final accent = observationTierAccent(context.palette, item.tier);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: accent.accent.withValues(alpha: 0.35),
              width: 2,
            ),
          ),
        ),
        padding: const EdgeInsets.only(left: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.phenomenon,
                    style: context.text.subBody.copyWith(
                      color: context.palette.textBody,
                    ),
                  ),
                ),
                _buildTermToggle(context, accent),
              ],
            ),
            if (_expanded) _buildTerminology(context, item),
            if (item.evidence.isNotEmpty)
              _buildEvidence(context, item.evidence),
            if (item.readerImpact.isNotEmpty)
              Text(
                '$kReaderImpactLabel${item.readerImpact}',
                style: context.text.caption.copyWith(
                  color: context.palette.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTermToggle(BuildContext context, DiagnosisAccent accent) {
    return InkWell(
      key: dimensionTermToggleKey(widget.item.dimension),
      onTap: () => setState(() => _expanded = !_expanded),
      borderRadius: BorderRadius.circular(AppRadius.xs),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xs,
          vertical: AppSpacing.xxs,
        ),
        child: Text(
          _expanded ? '收起术语' : '术语',
          style: context.text.microCaption.copyWith(
            color: _expanded ? accent.accent : context.palette.textTertiary,
            decoration: TextDecoration.underline,
            decorationColor: context.palette.border,
          ),
        ),
      ),
    );
  }

  Widget _buildTerminology(
    BuildContext context,
    DiagnosisObservationCard item,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xxs),
      child: Wrap(
        spacing: AppSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (item.dimensionName.isNotEmpty)
            Text(item.dimensionName, style: context.text.microCaption),
          Text(item.dimension, style: context.text.microCaption),
        ],
      ),
    );
  }

  Widget _buildEvidence(BuildContext context, List<String> evidence) {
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
}
