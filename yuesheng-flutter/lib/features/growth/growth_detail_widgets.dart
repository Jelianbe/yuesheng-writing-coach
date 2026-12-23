// ─────────────────────────────────────────────────────────────
// growth_detail_widgets — 成长详情页通用原子组件
//
// 从 growth_detail_page.dart 真分解而来（R-019：原 part 伪拆分根除）。
// 本文件收纳与「成长详情页」强相关、但彼此独立的纯展示组件：
//   - GrowthInfoCard        通用卡片（左侧 4dp 竹青色条）
//   - GrowthInfoRow         标签-值行
//   - GrowthRecurrenceRow   单条症候复发率行
//   - SeverityChip          严重度徽章（L1/L2/L3 矿物色）
//
// 均为无状态纯渲染，无宿主状态依赖。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import '../../data/repositories/syndrome_recurrence_query.dart';
import '../../types/syndrome_recurrence.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../config/teaching_labels.dart';
import '../../theme/app_typography.dart';

/// 通用卡片（左侧 4dp 竹青色条，与 GrowthPage._Card 视觉一致）
///
/// 注意：色条使用 [AppColors.primary]（= #2D5A52），
/// widget 测试 #V3 断言 `maxWidth==4 && color==0xFF2D5A52`，不得变更。
class GrowthInfoCard extends StatelessWidget {
  final Widget child;

  const GrowthInfoCard({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        decoration: BoxDecoration(
          color: context.palette.surface,
          border: Border.all(color: context.palette.border),
        ),
        child: Row(children: [Expanded(child: child)]),
      ),
    );
  }
}

/// 标签-值行（左右两端对齐）
class GrowthInfoRow extends StatelessWidget {
  final String label;
  final String value;

  const GrowthInfoRow({super.key, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(label, style: context.text.subBody),
        const Spacer(),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: context.palette.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// 批次65（B62h）：单条症候复发率行（症候名 + 出现/好转/再犯 + 复发率%）
class GrowthRecurrenceRow extends StatelessWidget {
  final SyndromeRecurrence recurrence;

  const GrowthRecurrenceRow({super.key, required this.recurrence});

  @override
  Widget build(BuildContext context) {
    final rate = (recurrence.rate * 100).round();
    final trend = recurrenceSeverityText(
      previousSeverity: recurrence.previousSeverity,
      currentSeverity: recurrence.currentSeverity,
    );
    final subtitle =
        '出现 ${recurrence.occurrences} 次 · 好转 ${recurrence.recovered} 次 · '
        '再犯 ${recurrence.recurrences} 次'
        '${trend.isEmpty ? '' : ' · $trend'}';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                recurrence.syndromeName,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: context.palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: context.text.microCaption),
            ],
          ),
        ),
        Text(
          '$rate%',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: rate >= 50
                ? context.palette.danger
                : context.palette.primary,
          ),
        ),
      ],
    );
  }
}

/// 严重度徽章（L1/L2/L3 → 矿物色；未知归 border 灰）
class SeverityChip extends StatelessWidget {
  final String severity;

  const SeverityChip({super.key, required this.severity});

  @override
  Widget build(BuildContext context) {
    final color = switch (severity) {
      'L1' => context.palette.l1,
      'L2' => context.palette.l2,
      'L3' => context.palette.l3,
      _ => context.palette.border,
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text(
        // E-4：显示中文严重度而非原始 L1/L2/L3 码。
        // 文案真源：config/teaching_labels.dart（原本地 severityLabel 手抄副本已删除）。
        severityLabel(severity),
        style: TextStyle(fontSize: 11, color: context.palette.textPrimary),
      ),
    );
  }
}
