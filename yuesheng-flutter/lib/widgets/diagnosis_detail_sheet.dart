// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet — 诊断详情面板（批 1）
//
// 载体：bottom sheet（可拖到 92%），无页签、单一纵向流。
// 分区顺序：剧情层（需要留意 → 值得保留 → 风格特征）→ 表达层（症候）→ 建议段。
// 无观察数据 ⇒ 剧情层分区不渲染；建议 null/空 ⇒ 建议段整体不渲染。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../services/diagnosis_summary_card_payload.dart';
import '../services/message_card_service.dart';
import '../services/observation_tier.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card.dart';
import 'diagnosis_tail_plain_section.dart';
import 'discovery_folded_section.dart';
import 'yue_sheet.dart';

// ── DSS 尺寸（授权常量，逐字不可改）──
const double kDetailMin = 0.34;
const double kDetailInitial = 0.66;
const double kDetailMax = 0.92;

// ── 授权文案常量（逐字不可改 / 不可增）──
const String kDetailTitleSuffix = ' · 诊断详情';
const String kDetailHeadNote =
    '观察不是评分，也不是读者调查：只写「文本里有什么」和「这样写通常会带来什么效果」，判断留给你。';
const String kLayerPlot = '剧情层';
const String kLayerExpr = '表达层';
const String kLayerPlotNote = '叙事怎么走的';
const String kLayerExprNote = '字句上的技术问题';
const String kAdviceTitle = '教练建议（方向，不是改稿）';
const String kAdviceFooter = '不给成稿段落。怎么写，是你的活儿。';

/// 打开诊断详情面板。[focusTier] 非空时滚动定位到对应三档分组。
Future<void> showDiagnosisDetailSheet(
  BuildContext context, {
  required DiagnosisSummaryCardPayload payload,
  String? focusTier,
}) {
  return showYueModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) =>
        _DiagnosisDetailSheet(payload: payload, focusTier: focusTier),
  );
}

class _DiagnosisDetailSheet extends StatefulWidget {
  final DiagnosisSummaryCardPayload payload;
  final String? focusTier;

  const _DiagnosisDetailSheet({required this.payload, this.focusTier});

  @override
  State<_DiagnosisDetailSheet> createState() => _DiagnosisDetailSheetState();
}

class _DiagnosisDetailSheetState extends State<_DiagnosisDetailSheet> {
  late final Map<String, GlobalKey> _groupKeys = {
    for (final tier in const ['watch', 'keep', 'style'])
      tier: GlobalKey(debugLabel: 'detail-group-$tier'),
  };

  DiagnosisSummaryCardPayload get _payload => widget.payload;

  @override
  void initState() {
    super.initState();
    if (widget.focusTier != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToTier(widget.focusTier!);
      });
    }
  }

  void _scrollToTier(String tier) {
    final key = _groupKeys[tier];
    final context = key?.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(context, duration: Duration.zero, alignment: 0.1);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      minChildSize: kDetailMin,
      initialChildSize: kDetailInitial,
      maxChildSize: kDetailMax,
      builder: (context, scrollController) {
        return SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(context),
              if (_payload.observations.isNotEmpty) _buildPlotSection(context),
              if (_payload.syndromes.isNotEmpty) _buildExprSection(context),
              DiagnosisTailPlainSection(
                rootCauseAnalysis: _payload.rootCauseAnalysis,
                feedbackSummary: _payload.feedbackSummary,
                nextFocus: _payload.nextFocus,
              ),
              if (_payload.discovery != null)
                DiscoveryFoldedSection(section: _payload.discovery),
              if ((_payload.advice ?? '').trim().isNotEmpty)
                _buildAdviceSection(context),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final chapter = _payload.chapterTitle?.trim();
    final title = (chapter != null && chapter.isNotEmpty)
        ? '$chapter$kDetailTitleSuffix'
        : '诊断详情';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.text.titleLg),
        const SizedBox(height: AppSpacing.xs),
        Text(kDetailHeadNote, style: context.text.caption),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  // ── 剧情层 ──

  Widget _buildPlotSection(BuildContext context) {
    final groups = <({String tier, String label})>[
      (tier: 'watch', label: kTierWatch),
      (tier: 'keep', label: kTierKeep),
      (tier: 'style', label: kTierStyle),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, kLayerPlot, kLayerPlotNote),
        const SizedBox(height: AppSpacing.sm),
        for (final group in groups)
          _buildPlotGroup(context, tier: group.tier, label: group.label),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  Widget _buildPlotGroup(
    BuildContext context, {
    required String tier,
    required String label,
  }) {
    final items = _payload.observations.where((o) => o.tier == tier).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      key: _groupKeys[tier],
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label ${items.length}', style: context.text.formLabel),
        const SizedBox(height: AppSpacing.xs),
        for (final item in items) _buildObservationItem(context, item),
        const SizedBox(height: AppSpacing.sm),
      ],
    );
  }

  Widget _buildObservationItem(
    BuildContext context,
    DiagnosisObservationCard item,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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

  // ── 表达层 ──

  Widget _buildExprSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, kLayerExpr, kLayerExprNote),
        const SizedBox(height: AppSpacing.sm),
        for (final syndrome in _payload.syndromes)
          _buildSyndromeItem(context, syndrome),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  Widget _buildSyndromeItem(
    BuildContext context,
    DiagnosisSyndromeCard syndrome,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(syndrome.name, style: context.text.subBody),
              const SizedBox(width: AppSpacing.xs),
              _severityBadge(context, syndrome.severity),
            ],
          ),
          if (syndrome.evidence.isNotEmpty)
            _buildEvidence(context, syndrome.evidence),
          if ((syndrome.readerImpact ?? '').isNotEmpty)
            Text(
              '$kReaderImpactLabel${syndrome.readerImpact}',
              style: context.text.caption,
            ),
        ],
      ),
    );
  }

  Widget _severityBadge(BuildContext context, String severity) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(severity, style: context.text.microCaption),
    );
  }

  // ── 建议段 ──

  Widget _buildAdviceSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(kAdviceTitle, style: context.text.formLabel),
        const SizedBox(height: AppSpacing.xs),
        Text(_payload.advice!.trim(), style: context.text.subBody),
        const SizedBox(height: AppSpacing.xs),
        Text(kAdviceFooter, style: context.text.caption),
      ],
    );
  }

  // ── 共用 ──

  Widget _sectionTitle(BuildContext context, String layer, String note) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(layer, style: context.text.title),
        const SizedBox(width: AppSpacing.xs),
        Text('· $note', style: context.text.caption),
      ],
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
