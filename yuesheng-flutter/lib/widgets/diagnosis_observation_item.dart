// ─────────────────────────────────────────────────────────────
// DiagnosisObservationItem — 剧情层单条观察（F1–F5，2026-12-10 形态对齐）
//
// 首行 = **固定九维中文名**（`kDimensionLabels`）+ 判据 pill 同行；
// 现象句降为 12px 次级色；引文带左竖线；预计效果独立浅底块。
//
// 2026-12-10 舰长重裁：推翻 2026-12-06「默认态不出现九维中文名」的**剧情层**部分；
//   模型自填 `dimension_name` 只落库、不上屏；「术语」折叠按钮随之删除（原为其代偿物）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../config/dimension_labels.dart';
import '../services/payloads/diagnosis_summary_card_payload.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card.dart';

/// F5 引文竖线的量尺：用例要断言**实测高度 > 0**（不是「存在一个 2px 容器」）。
/// 2026-12-10 真机取证：竖线只有 width、没有 height，在无界高度里被测成 0×0，
/// 之前那条只数形状的用例照样绿。
const Key evidenceBarKey = ValueKey('observation-evidence-bar');

class DiagnosisObservationItem extends StatelessWidget {
  final DiagnosisObservationCard item;

  const DiagnosisObservationItem({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final accent = observationTierAccent(context.palette, item.tier);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Container(
        decoration: BoxDecoration(border: entryAccentBorder(accent.accent)),
        padding: const EdgeInsets.only(left: kEntryBarInset),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDimensionHeader(context),
            const SizedBox(height: AppSpacing.xxs),
            // F3：现象句回 12px 次级色，不再当标题。
            Text(
              item.phenomenon,
              style: context.text.caption.copyWith(
                fontSize: 12,
                color: context.palette.textSecondary,
              ),
            ),
            if (item.evidence.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xxs),
                child: _buildEvidence(context, item.evidence),
              ),
            if (item.readerImpact.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xxs),
                child: _ImpactBlock(text: item.readerImpact),
              ),
          ],
        ),
      ),
    );
  }

  /// F1 + F2：维度名打头，判据 pill 同行（pill 多了自动换行）。
  Widget _buildDimensionHeader(BuildContext context) {
    final label = kDimensionLabels[item.dimension] ?? '';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (label.isNotEmpty) ...[
          Text(
            label,
            style: context.text.microCaption.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
        Expanded(child: _buildCriterionTags(context, item)),
      ],
    );
  }

  /// F2：判据标签 pill 化 —— `[违背意图]` 红底 / `[显著]` 绿底。
  ///
  /// 文字字面沿用 `kTagIntentAgainst` / `kTagVisibilityPronounced`，只改载体；
  /// 两枚标签均来自模型原生字段，缺失就不渲染（数据诚实，不猜）。
  Widget _buildCriterionTags(
    BuildContext context,
    DiagnosisObservationCard item,
  ) {
    final palette = context.palette;
    final tags = <({String label, DiagnosisAccent accent})>[
      if (item.intentAlignment == 'against')
        (
          label: kTagIntentAgainst,
          accent: DiagnosisAccent(palette.l3Text, palette.l3),
        ),
      if (item.visibility == 'pronounced')
        (
          label: kTagVisibilityPronounced,
          accent: DiagnosisAccent(palette.primary, palette.primarySoft),
        ),
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xxs,
      children: [
        for (final tag in tags)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xxs,
            ),
            decoration: BoxDecoration(
              color: tag.accent.bg,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Text(
              '[${tag.label}]',
              style: context.text.microCaption.copyWith(
                fontWeight: FontWeight.w600,
                color: tag.accent.accent,
              ),
            ),
          ),
      ],
    );
  }

  /// F5：引文带 2px 主色浅竖线 + 弱化色。
  ///
  /// 竖线用独立 2px `Container` 而非 `Border`：条目骨架测试按「2px 左边框」
  /// 识别引导条，若引文也用 Border 会把骨架计数污染（同一屏两种 2px 语义）。
  ///
  /// 2026-12-10 修（真机取证暴露）：原先只有 `width: 2`、没有 height，
  /// 落在 Column 的无界高度里被测成 0×0，真机上竖线根本不存在；用例只数了
  /// 「存在一个 2px 的 Container」，形同没有。现改为 `IntrinsicHeight` +
  /// `CrossAxisAlignment.stretch`，高度由引文内容撑开；用例断言实测
  /// `height > 0`（见 `test/widgets/diagnosis_observation_item_f5_test.dart`）。
  Widget _buildEvidence(BuildContext context, List<String> evidence) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            key: evidenceBarKey,
            width: 2,
            color: context.palette.primary.withValues(alpha: 0.3),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final quote in evidence)
                  Text(
                    '“$quote”',
                    style: context.text.caption.copyWith(
                      color: context.palette.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// F4：预计效果独立浅底圆角块（`预计效果：` 加粗，与正文分出层次）。
class _ImpactBlock extends StatelessWidget {
  final String text;

  const _ImpactBlock({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: kReaderImpactLabel,
              style: context.text.caption.copyWith(
                fontWeight: FontWeight.w600,
                color: context.palette.textSecondary,
              ),
            ),
            TextSpan(
              text: text,
              style: context.text.caption.copyWith(
                color: context.palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
