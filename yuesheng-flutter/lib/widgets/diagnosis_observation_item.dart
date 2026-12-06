// ─────────────────────────────────────────────────────────────
// DiagnosisObservationItem — 剧情层单条观察（默认人话 + 术语可展开）
//
// 默认态只出通俗说法 + 现象 / 证据 / 预计效果，不出现维度 key 与中文名；
// 点行尾「术语」才展开维度中文名与 key。展开态纯本地状态，不重新取数。
//
// 文案真源：`services/dimension_plain_language.dart`（待舰长过目）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../services/diagnosis_summary_card_payload.dart';
import '../services/dimension_plain_language.dart';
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
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  dimensionPlainLanguage(item.dimension),
                  style: context.text.caption,
                ),
              ),
              _buildTermToggle(context),
            ],
          ),
          if (_expanded) _buildTerminology(context, item),
          Text(item.phenomenon, style: context.text.subBody),
          if (item.evidence.isNotEmpty) _buildEvidence(context, item.evidence),
          if (item.readerImpact.isNotEmpty)
            Text(
              '$kReaderImpactLabel${item.readerImpact}',
              style: context.text.caption,
            ),
        ],
      ),
    );
  }

  Widget _buildTermToggle(BuildContext context) {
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
          style: context.text.microCaption,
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
