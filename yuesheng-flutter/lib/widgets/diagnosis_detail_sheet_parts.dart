// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet 结构件（常量 / 标题 / 剧情层）
//
// 从 `diagnosis_detail_sheet.dart` 拆出（R-019 文件级 ≤300 行）：面板状态与
// 滚动定位留在主文件，本文件只放「无状态渲染件」与授权常量。
// 消费方：`diagnosis_detail_sheet.dart`；测试经主文件 `export` 取常量。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../services/payloads/diagnosis_summary_card_payload.dart'
    show
        DiagnosisSummaryCardPayload,
        kObservationIssueError,
        kObservationIssueNoMarker,
        kObservationIssueNoSource,
        kObservationIssueTruncated,
        kObservationStatusAbsent,
        kObservationStatusUnknown,
        kPlotObservationErrorPlaceholder,
        kPlotObservationNoMarkerPlaceholder,
        kPlotObservationNoSourcePlaceholder,
        kPlotObservationPendingPlaceholder,
        kPlotObservationTruncatedPlaceholder;
import '../services/observation_tier.dart';
import '../theme/app_typography.dart';
import 'diagnosis_observation_item.dart';
import 'diagnosis_plot_dropped_notice.dart';

// ── DSS 尺寸（授权常量，逐字不可改）──
const double kDetailMin = 0.34;
const double kDetailInitial = 0.66;
const double kDetailMax = 0.92;

// ── 授权文案常量（逐字不可改 / 不可增）──
const String kDetailTitleSuffix = ' · 诊断详情';
const String kDetailHeadNote =
    '下面「剧情层」「表达层」不是评分，也不是读者调查：只写文本里有什么、这样写通常会带来什么效果，判断留给你。末段「教练建议」是方向，不是判决。';
const String kLayerPlot = '剧情层';
const String kLayerExpr = '表达层';
const String kLayerPlotNote = '叙事怎么走的';
const String kLayerExprNote = '字句上的技术问题';
const String kAdviceTitle = '教练建议（方向，不是改稿）';
const String kAdviceFooter = '不给成稿段落。怎么写，是你的活儿。';

const String kDetailPlotAbsentPlaceholder = '本章未能获取剧情观察，字句诊断不受影响';
const String kDetailPlotClearPlaceholder = '本章已观察，没有值得展开的现象';
const Key kDetailPlotAbsentKey = Key('detail-plot-absent'),
    kDetailPlotClearKey = Key('detail-plot-clear');
const Key kDetailPlotNoMarkerKey = Key('detail-plot-no-marker'),
    kDetailPlotTruncatedKey = Key('detail-plot-truncated'),
    kDetailPlotErrorKey = Key('detail-plot-error'),
    kDetailPlotNoSourceKey = Key('detail-plot-no-source');

/// 有观察但全部未通过「可数事实」硬拦时的空态 Key（T-20261210-08）。
const Key kDetailPlotRejectedKey = Key('detail-plot-rejected');

/// 2026-12-11：详情面板「全被引文校验挡下」的带条数空态（与卡体
/// `kPlotUnbackedKey` 同口径，句面属面板侧独立占位）。
const Key kDetailPlotUnbackedKey = Key('detail-plot-unbacked');

/// 2026-12-25：异步观察仍在生成（与卡体 `kPlotPendingKey` 同口径，回执 §二十五）。
const Key kDetailPlotPendingKey = Key('detail-plot-pending');

/// 标题 + 顶部说明。
Widget detailHeader(BuildContext context, DiagnosisSummaryCardPayload payload) {
  final chapter = payload.chapterTitle?.trim();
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

/// 分区标题：左侧 3×16 色条。
///
/// ★ 2026-12-08 真机实测后收敛（T-20261208-12）：色条**不再按层取色**，
///   两段统一取 [sectionBarColor] 的中性深墨；颜色只留给档位/严重度一个语义，
///   层的区分由字号、字重与分区之间的 1px 分隔线承担。
Widget detailSectionTitle(
  BuildContext context,
  String layer,
  String note, {
  required Color accent,
}) {
  return Row(
    children: [
      Container(
        width: 3,
        height: 16,
        margin: const EdgeInsets.only(right: AppSpacing.sm),
        decoration: BoxDecoration(
          color: accent,
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
      ),
      Text(layer, style: context.text.title),
      const SizedBox(width: AppSpacing.xs),
      Text('· $note', style: context.text.caption),
    ],
  );
}

/// 分区之间的 1px 分隔线。
Widget detailDivider(BuildContext context) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Container(height: 1, color: context.palette.divider),
  );
}

/// 剧情层：三档分组（需要留意 → 值得保留 → 风格特征），空档不渲染。
Widget detailPlotSection(
  BuildContext context,
  DiagnosisSummaryCardPayload payload, {
  required Map<String, GlobalKey> groupKeys,
}) {
  final placeholder = _plotPlaceholderBody(context, payload);
  final groups = <({String tier, String label})>[
    (tier: 'watch', label: kTierWatch),
    (tier: 'keep', label: kTierKeep),
    (tier: 'style', label: kTierStyle),
  ];
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      detailSectionTitle(
        context,
        kLayerPlot,
        kLayerPlotNote,
        accent: sectionBarColor(context.palette),
      ),
      const SizedBox(height: AppSpacing.sm),
      if (placeholder != null)
        placeholder
      else ...[
        for (final group in groups)
          _plotGroup(
            context,
            payload,
            groupKeys: groupKeys,
            tier: group.tier,
            label: group.label,
          ),
        // 2026-12-25（回执 §二十六）：条目有剩余、但还被挡下几条时也要说。
        detailDroppedNotice(context, payload),
      ],
    ],
  );
}

/// 观察仍在生成时的详情占位（回执 §二十五）。
Text _plotPendingText(BuildContext context) => Text(
  kPlotObservationPendingPlaceholder,
  key: kDetailPlotPendingKey,
  style: context.text.caption,
);

Widget? _plotPlaceholderBody(
  BuildContext context,
  DiagnosisSummaryCardPayload payload,
) {
  final status = payload.observationStatus;
  final absent = status == kObservationStatusAbsent;
  final unknown = status == kObservationStatusUnknown;
  final unavailable = payload.observationUnavailable;
  // 2026-12-25：异步观察还没跑完 ⇒ 「生成中」，不落「未能获取」（回执 §二十五）。
  if (payload.observationPendingNow()) return _plotPendingText(context);
  if (!absent && !unknown && !unavailable && payload.observations.isNotEmpty) {
    return null;
  }
  if (unavailable) {
    final (text, key) = _unavailableCopy(payload.observationIssue);
    return Text(text, key: key, style: context.text.caption);
  }
  // T-20261210-08 / -11：有数据但全部观察被「可数事实」硬拦挡下 ⇒ 带条数的空态，
  // 不是「没有值得展开的现象」（后者会掩盖「模型报了但被闸挡了」）。
  // ★ 该分支**不依赖 absent**：上游落的是 present + 0 条目 + rejectedCount>0，
  //   此前把条件写成 `!absent && rejected>0`，一旦 status 往返退化成 absent
  //   就会静默掉回「未能获取」文案（舰长 2026-12-10 判「缺键即伪造」）。
  if (payload.rejectedObservationCount > 0) {
    return Text(
      '本章 ${payload.rejectedObservationCount} 条观察未通过可数校验',
      key: kDetailPlotRejectedKey,
      style: context.text.caption,
    );
  }
  // 2026-12-11：被「引文必须逐字落在本章正文里」硬拦挡下的条数。与上一条
  // 并列而不合并：合并成一个数就再也说不清是哪道闸挡的。同口径不依赖 absent。
  if (payload.unbackedObservationCount > 0) {
    return Text(
      '本章 ${payload.unbackedObservationCount} 条观察未通过引文校验',
      key: kDetailPlotUnbackedKey,
      style: context.text.caption,
    );
  }
  // T-20261210-11：status 缺键 ⇒ unknown，读侧**不猜**（不拿条目数回推 absent）。
  // 此时既不能声称「未能获取」（可能取过），也不能声称「已观察无现象」——
  // 故不落任何空态文案，等上游补写；存量旧卡该字段缺失者条目均非空，
  // 实际不会走到这里（真机库 9 张旧卡 observations 全为 3）。
  if (unknown) return null;
  final text = absent
      ? kDetailPlotAbsentPlaceholder
      : kDetailPlotClearPlaceholder;
  final key = absent ? kDetailPlotAbsentKey : kDetailPlotClearKey;
  return Text(text, key: key, style: context.text.caption);
}

(String, Key) _unavailableCopy(String? issue) {
  switch (issue) {
    case kObservationIssueTruncated:
      return (kPlotObservationTruncatedPlaceholder, kDetailPlotTruncatedKey);
    case kObservationIssueError:
      return (kPlotObservationErrorPlaceholder, kDetailPlotErrorKey);
    case kObservationIssueNoSource:
      return (kPlotObservationNoSourcePlaceholder, kDetailPlotNoSourceKey);
    case kObservationIssueNoMarker:
    default:
      return (kPlotObservationNoMarkerPlaceholder, kDetailPlotNoMarkerKey);
  }
}

Widget _plotGroup(
  BuildContext context,
  DiagnosisSummaryCardPayload payload, {
  required Map<String, GlobalKey> groupKeys,
  required String tier,
  required String label,
}) {
  final items = payload.observations.where((o) => o.tier == tier).toList();
  if (items.isEmpty) return const SizedBox.shrink();
  final accent = observationTierAccent(context.palette, tier);
  return Column(
    key: groupKeys[tier],
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // F6：`需要留意 ——（横线延伸）—— 1`，数字右端；色点连写取消。
      Row(
        children: [
          Text(
            label,
            style: context.text.formLabel.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: accent.accent,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Container(
              height: 1,
              color: accent.accent.withValues(alpha: 0.35),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '${items.length}',
            style: context.text.formLabel.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: accent.accent,
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.xs),
      for (final item in items) DiagnosisObservationItem(item: item),
      const SizedBox(height: AppSpacing.sm),
    ],
  );
}
