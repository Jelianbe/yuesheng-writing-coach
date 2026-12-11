// ─────────────────────────────────────────────────────────────
// diagnosis_card_chips — 诊断标签行 chip / 徽标族（C1-4 第 3 批下沉）
//
// 从 diagnosis_card.dart 下沉：症候 chip、教学状态 / 干预价值 / 跨块缺口 /
// 出现次数 / 作用维徽标、教学状态色点映射、干预价值档位文案表。
// 本批只位移：入参签名与回调集合逐字不变；不改行为 / 文案 / 判据 / 钉值。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/teaching_labels.dart';
import '../services/message_card_service.dart';
import '../services/syndrome_registry.dart';
import '../types/teaching_types.dart';
import 'diagnosis_card_support.dart';

/// 教学状态 → 色点颜色（批次 45：对齐 RN SyndromeTag P0-3，
/// 教学状态存在时色点优先显示教学状态色，否则回退严重度色）
Color teachingStateDotColor(BuildContext context, TeachingState state) =>
    switch (state) {
      TeachingState.identified => context.palette.warning, // 刚识别 → 警告色
      TeachingState.inProgress => context.palette.primaryDeep, // 训练中 → 信息竹青
      TeachingState.consolidating => context.palette.primary, // 趋稳中 → 成功竹青
      TeachingState.mastered => context.palette.disabledText, // 已掌握 → 禁用灰
    };

/// T-20261021-01：干预价值档位 → 徽标文案（卡片侧映射）。
///
/// high=值得练 / medium=可练；**low 与 null 不渲染**（low = 无信息量，
/// 渲染反而稀释诊断信号）。语义 ≠ severity：severity 答「问题多严重」，
/// iv 答「练了有没有用」（`intervention_value.dart` 头注）⇒ 徽标色系与
/// severity 矿物色分开（C7：不同色系），形态复用 [TeachingStateBadge]
/// 同款视觉参数。
const Map<String, String> _kIvLabels = {'high': '值得练', 'medium': '可练'};

/// 空症候提示 chip（R-019 清偿拆出）。
class SyndromeTagEmptyHint extends StatelessWidget {
  const SyndromeTagEmptyHint({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: context.palette.l1,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              CardText.emptyHint,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: context.palette.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个症候 chip：色点 + 名 + 严重度 + 干预价值徽标 + 教学状态标注
/// + 跨块因果缺口徽标 + 第 N 次出现角标。
/// E-9：教学状态非 identified 时标注「训练中/趋稳中/已掌握」，
/// 显式提示该症候已有对应训练介入（与训练建议卡互引）。
class SyndromeTagChip extends StatelessWidget {
  final DiagnosisSyndromeCard syndrome;
  final SeverityConfig severityConfig;
  final TeachingState? teachingState;
  final int occurrenceCount;
  final VoidCallback? onTap;

  const SyndromeTagChip({
    super.key,
    required this.syndrome,
    required this.severityConfig,
    this.teachingState,
    this.occurrenceCount = 0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cfg = severityConfig;
    // 批次 45：教学状态存在时色点优先显示教学状态色（对齐 RN SyndromeTag P0-3）
    final teachingState = this.teachingState;
    final dotColor = teachingState != null
        ? teachingStateDotColor(context, teachingState)
        : cfg.textColor;
    return InkWell(
      // sessionId 非空时可点击打开症候详情弹层（对齐 RN SyndromeTag onPress）
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: cfg.bgColor,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: _chipLabel(context, cfg, dotColor, teachingState),
      ),
    );
  }

  Widget _chipLabel(
    BuildContext context,
    SeverityConfig cfg,
    Color dotColor,
    TeachingState? teachingState,
  ) {
    final s = syndrome;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          margin: const EdgeInsets.only(right: AppSpacing.xs),
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        Text(
          s.name,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: cfg.textColor,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          severityLabel(s.severity),
          style: TextStyle(
            fontSize: 11,
            color: cfg.textColor.withValues(alpha: 0.85),
          ),
        ),
        // T-20261021-01：干预价值徽标——severity 标签之后（卡 §三落点）。
        // high=值得练 / medium=可练；low 与 null 不渲染。
        ..._ivBadge(context, s),
        ..._trailingBadges(context, cfg, dotColor, teachingState),
      ],
    );
  }

  /// chip 尾部徽标槽位（R-019 清偿：T-20261021-01 插入 iv 徽标后
  /// [_chipLabel] 会超 50 行阈值，故把尾部徽标族 spread 化；
  /// 顺序口径不变）。
  ///
  /// 顺序：教学状态 → 跨块因果缺口 → 第 N 次出现 → 作用维（T-20261110-12）。
  List<Widget> _trailingBadges(
    BuildContext context,
    SeverityConfig cfg,
    Color dotColor,
    TeachingState? teachingState,
  ) {
    final s = syndrome;
    // 教学状态标签真源：config/teaching_labels.dart。E-9：仅已介入训练的
    // 状态才标注（teachingState 为 null/identified 时 chip 不标注）。
    final stateLabel = switch (teachingState) {
      null || TeachingState.identified => null,
      final s => kTeachingStateLabels[s],
    };
    final occurrence = occurrenceCount;
    final role = roleOf(s.syndromeId); // T-20261110-12：返 null ⇒ 不渲染（04 空态口径）
    return [
      if (stateLabel != null) ...[
        const SizedBox(width: 4),
        TeachingStateBadge(label: stateLabel, color: dotColor),
      ],
      ..._pendingBadge(context, s, dotColor),
      if (occurrence >= 2) ...[
        const SizedBox(width: 4),
        OccurrenceBadge(occurrence: occurrence, color: cfg.textColor),
      ],
      if (role != null) ...[
        const SizedBox(width: 4),
        TeachingStateBadge(
          label: '${CardText.roleLabel}$role',
          color: cfg.textColor,
        ),
      ],
    ];
  }

  /// T-20261021-01：干预价值徽标（high=值得练 / medium=可练）。
  ///
  /// low 与 null **不渲染**（low = 无信息量，渲染反而稀释诊断信号）。
  /// 色系与 severity 矿物色分开（C7：不同色系、不得同形）；徽标形态复用
  /// [TeachingStateBadge] 同款视觉参数（10px/w600/12% alpha 底）。
  List<Widget> _ivBadge(BuildContext context, DiagnosisSyndromeCard s) {
    final label = _kIvLabels[s.interventionValue];
    if (label == null) return const [];
    return [
      const SizedBox(width: 4),
      TeachingStateBadge(label: label, color: context.palette.success),
    ];
  }

  /// W-15-B：跨块因果缺口徽标——该条结论「暂时无法判断」（依赖分片外
  /// 信息）。复用既有徽标形态（同色系，不新造视觉语言）；非 pending 返空。
  List<Widget> _pendingBadge(
    BuildContext context,
    DiagnosisSyndromeCard s,
    Color dotColor,
  ) => s.pendingContext == true
      ? [
          const SizedBox(width: 4),
          TeachingStateBadge(label: '暂时无法判断', color: dotColor),
        ]
      : const [];
}

/// E-9：教学状态小徽标（训练中/趋稳中/已掌握）
class TeachingStateBadge extends StatelessWidget {
  final String label;
  final Color color;

  const TeachingStateBadge({
    super.key,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// 第 N 次出现角标（仅 N ≥ 2 时调用）
class OccurrenceBadge extends StatelessWidget {
  final int occurrence;
  final Color color;

  const OccurrenceBadge({
    super.key,
    required this.occurrence,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      '×$occurrence',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: color.withValues(alpha: 0.9),
      ),
    );
  }
}
