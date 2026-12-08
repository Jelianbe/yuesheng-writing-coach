// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCard — 诊断摘要卡（批 1 · 裁点 1 乙）
//
// 流内只放一句结论 + 三档计数（可点进详情对应分组）+ 详情入口；
// 症候明细与剧情层观察全部迁入 DiagnosisDetailSheet。
// 无观察数据时不渲染计数行（数据诚实，不造空区）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../services/diagnosis_summary_card_payload.dart';
import '../services/observation_tier.dart';
import '../theme/app_typography.dart';
import 'diagnosis_detail_sheet.dart';

/// 详情入口文案（授权常量，逐字不可改）。
const String kSummaryEntry = '查看详情';

/// 空态定位 Key（稳定标识，供测试断言；与占位文案分置，文案定稿不动 Key）。
const Key kPlotAbsentKey = Key('plot-observation-absent');
const Key kPlotClearKey = Key('plot-observation-clear');

class DiagnosisSummaryCard extends StatelessWidget {
  final DiagnosisSummaryCardPayload payload;

  const DiagnosisSummaryCard({super.key, required this.payload});

  /// 便利构造：从 Message.content 的 JSON 解析 payload。
  /// 解析失败兜底返回空卡（不抛、不回退原始 JSON 气泡）。
  static DiagnosisSummaryCard fromMessageContent(
    String content, {
    Key? key,
    String? sessionId,
    String? messageId,
  }) {
    try {
      final payload = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(content) as Map<String, dynamic>,
      );
      return DiagnosisSummaryCard(key: key, payload: payload);
    } catch (_) {
      return DiagnosisSummaryCard(
        key: key,
        payload: DiagnosisSummaryCardPayload(
          conclusion: '',
          keepCount: 0,
          watchCount: 0,
          styleCount: 0,
          diagnosisId: '',
        ),
      );
    }
  }

  void _openDetail(BuildContext context, {String? focusTier}) {
    showDiagnosisDetailSheet(context, payload: payload, focusTier: focusTier);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: context.palette.surfaceWhite,
        border: Border.fromBorderSide(
          BorderSide(color: context.palette.border),
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (payload.conclusion.isNotEmpty)
            Text(payload.conclusion, style: context.text.title),
          if (!payload.hasObservationData) ...[
            const SizedBox(height: AppSpacing.sm),
            _buildEmptyState(
              context,
              key: kPlotAbsentKey,
              placeholder: kPlotObservationAbsentPlaceholder,
            ),
          ] else if (payload.observations.isEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            _buildEmptyState(
              context,
              key: kPlotClearKey,
              placeholder: kPlotObservationClearPlaceholder,
            ),
          ] else ...[
            const SizedBox(height: AppSpacing.sm),
            _buildCountRow(context),
          ],
          const SizedBox(height: AppSpacing.sm),
          _buildEntry(context),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required Key key,
    required String placeholder,
  }) {
    return Text(key: key, placeholder, style: context.text.caption);
  }

  Widget _buildCountRow(BuildContext context) {
    final chips = <_TierChip>[
      _TierChip(label: kTierKeep, count: payload.keepCount, tier: 'keep'),
      _TierChip(label: kTierWatch, count: payload.watchCount, tier: 'watch'),
      _TierChip(label: kTierStyle, count: payload.styleCount, tier: 'style'),
    ];
    return Row(
      children: [
        for (final chip in chips) ...[
          _buildChip(context, chip),
          const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }

  Widget _buildChip(BuildContext context, _TierChip chip) {
    final accent = observationTierAccent(context.palette, chip.tier);
    return Opacity(
      opacity: chip.count == 0 ? kTierMutedAlpha : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _openDetail(context, focusTier: chip.tier),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: accent.bg,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: chip.tier == 'style'
                ? Border.all(color: context.palette.borderSoft)
                : null,
          ),
          child: Text(
            '${chip.label} ${chip.count}',
            style: context.text.microCaption.copyWith(
              fontWeight: FontWeight.w600,
              color: accent.accent,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEntry(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton(
        onPressed: () => _openDetail(context),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              kSummaryEntry,
              style: context.text.subBody.copyWith(
                color: context.palette.primary,
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: context.palette.primary),
          ],
        ),
      ),
    );
  }
}

/// 摘要卡计数行的一档（内部值对象，不对外暴露）。
class _TierChip {
  final String label;
  final int count;
  final String tier;

  const _TierChip({
    required this.label,
    required this.count,
    required this.tier,
  });
}
