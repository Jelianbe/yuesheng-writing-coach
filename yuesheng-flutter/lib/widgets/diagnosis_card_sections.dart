// ─────────────────────────────────────────────────────────────
// diagnosis_card_sections — 诊断卡壳层叶子区块（C1-4 第 3 批下沉）
//
// 从 diagnosis_card.dart 下沉：Header/meta、整体判定区、逻辑链同源提示、
// 读者层弱提示、改写建议块。诊断依据/归因/根因/小结/下一步重点见
// diagnosis_card_reasoning.dart。这些区块只依赖 widget 既有字段 +
// BuildContext（动画控制器由主卡传入），不读 State 私有可变成员、
// 不直连仓库。本批只位移：不改行为 / 文案 / 判据 / 钉值。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../services/message_card_service.dart';
import '../services/syndrome_registry.dart';
import '../theme/app_typography.dart';
import '../types/teaching_types.dart';
import 'diagnosis_card_support.dart';

// ── Header：本次诊断 · N 个问题 · N% 信心 · 展开/收起 ▾ ──

/// Header 行：标题 + 问题数 + 展开箭头（展开动画控制器由主卡传入）。
class DiagnosisHeader extends StatelessWidget {
  final int syndromeCount;
  final AnimationController expandAnim;
  final VoidCallback onTap;

  const DiagnosisHeader({
    super.key,
    required this.syndromeCount,
    required this.expandAnim,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.analytics_outlined,
                size: 18,
                color: context.palette.textPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                CardText.headerTitle,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: context.palette.textPrimary,
                ),
              ),
              const Spacer(),
              _headerMeta(context),
            ],
          ),
        ),
      ),
    );
  }

  /// Header 尾部：问题数 · 信心 · 展开箭头（R-019 清偿拆出）。
  Widget _headerMeta(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$syndromeCount${CardText.problemSuffix}',
          style: context.text.subBody,
        ),
        const SizedBox(width: 8),
        RotationTransition(
          turns: Tween(
            begin: 0.0,
            end: 0.5,
          ).animate(CurvedAnimation(parent: expandAnim, curve: Curves.easeOut)),
          child: Icon(
            Icons.keyboard_arrow_down,
            size: 20,
            color: context.palette.textTertiary,
          ),
        ),
      ],
    );
  }
}

/// P1-7：常驻弱提示——「逐条问题点，不是整篇总评」。
class DiagnosisNotOverallHint extends StatelessWidget {
  const DiagnosisNotOverallHint({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 4, AppSpacing.lg, 0),
      child: Text(
        '以下是逐条问题点，不是对整篇的总评',
        style: context.text.caption.copyWith(
          color: context.palette.textTertiary,
          fontSize: 11,
        ),
      ),
    );
  }
}

// ── ADR-0006：整体判定区（结构完整度诊断，非文学打分）──

/// 呈现规则（C-4）：
/// - verdict 三档 + 覆盖度标注（H-3 缺 coverage 不渲染——widget.overall
///   为 null 时整体跳过）；
/// - **无任何数字分数**（R-009 用户主权：「好不好」的最终判断权在学员）；
/// - 尾部诚实边界句：文笔/情绪感染/意象留存等维度不在系统覆盖内
///   （尺子转换方案 C 档豁免），防「系统看起来什么都能评」的信任透支。
class DiagnosisOverallSection extends StatelessWidget {
  final OverallDiagnosis? overall;

  const DiagnosisOverallSection({super.key, this.overall});

  @override
  Widget build(BuildContext context) {
    final overall = this.overall;
    if (overall == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _headerRow(context, overall),
          const SizedBox(height: 2),
          Text(
            overall.verdict,
            style: context.text.title.copyWith(fontWeight: FontWeight.w600),
          ),
          ...overall.reasons.map((reason) => _reasonLine(context, reason)),
          if (overall.keep != null && overall.keep!.isNotEmpty)
            _overallLine(context, '最值得保持：${overall.keep}'),
          if (overall.priority.isNotEmpty)
            _overallLine(context, '建议先改：${overall.priority.join(' → ')}'),
          const SizedBox(height: 4),
          Text(
            '以上是结构层面的判断。文笔质感、情绪感染力、主题立意这些维度不在系统覆盖内，靠你自己或真人教练。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// 整体判定标题行：标题 + 覆盖度标注（H-1 的呈现侧对应——局部结论必须显式）。
  Widget _headerRow(BuildContext context, OverallDiagnosis overall) {
    return Row(
      children: [
        Text(
          '整体判定',
          style: context.text.caption.copyWith(
            color: context.palette.textTertiary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          overall.coverage,
          style: context.text.caption.copyWith(
            color: context.palette.textTertiary,
            fontSize: 11,
          ),
        ),
      ],
    );
  }

  Widget _reasonLine(BuildContext context, String reason) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 2),
    child: Text(
      '· $reason',
      style: context.text.caption.copyWith(
        color: context.palette.textSecondary,
        fontSize: 11,
        height: 1.4,
      ),
    ),
  );

  Widget _overallLine(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      text,
      style: context.text.caption.copyWith(
        color: context.palette.textSecondary,
        fontSize: 11,
      ),
    ),
  );
}

// ── 逻辑链同源提示（ADR-C146 步 3/B3）：卡级、数据驱动、零模型参与 ──

/// 当本轮诊断命中 ≥2 条「逻辑链」症候（P007/P016/P017/P036）时，提示这些
/// 问题可能同源（事件逻辑没立住）。这是**归因提示，不是合并**——各条仍单独
/// 成条展示，本提示只点出「它们可能指向同一个根因」。
///
/// 为什么不判「同一段」：evidence 无段号/偏移信息（`DiagnosisSyndromeCard.
/// evidence` 是纯字符串列表），「同一段」无法可靠判定；故降级为「卡级」
/// 提示（本轮含多条逻辑链症候即提示），用可靠性换掉段级精度。见 ADR-C146 §4。
class DiagnosisLogicChainHint extends StatelessWidget {
  final List<DiagnosisSyndromeCard> syndromes;

  const DiagnosisLogicChainHint({super.key, required this.syndromes});

  @override
  Widget build(BuildContext context) {
    final logicHits = syndromes
        .where((s) => kLogicChainSyndromeIds.contains(s.syndromeId))
        .toList();
    if (logicHits.length < 2) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '这几条问题可能同源',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '以下 ${logicHits.length} 条（${logicHits.map((s) => s.name).join('、')}）'
            '往往指向同一个根因：这一段的事件逻辑没立住。先补逻辑，再逐条修。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// ── 读者层弱提示：题材选择/受众匹配/可读性不在文本诊断覆盖内 ──

/// 视觉刻意做弱（灰字、小一号、Divider 隔开），不与正常症候条目抢注意力。
class DiagnosisReaderLayerHint extends StatelessWidget {
  const DiagnosisReaderLayerHint({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: context.palette.border),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '读者层 · 需自行判断',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '以上是文本层面的问题。题材选择、受众匹配、读者会不会想读下去——这部分我覆盖不了，请自行判断。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// ── 改写建议块：品牌竹青 #E8F0EE 底 + 左竹青 #2D5A52 条 ──

class DiagnosisRewriteBlock extends StatelessWidget {
  final List<String> suggestedActions;

  const DiagnosisRewriteBlock({super.key, required this.suggestedActions});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        decoration: BoxDecoration(color: context.palette.l1),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      CardText.rewriteTitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: context.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < suggestedActions.length; i++)
                      _rewriteAction(context, i),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 单条改写建议行（序号 + 文本；R-019 清偿拆出）。
  Widget _rewriteAction(BuildContext context, int index) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: index == suggestedActions.length - 1 ? 0 : AppSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${index + 1}.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.primary,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              suggestedActions[index],
              style: TextStyle(
                fontSize: 13,
                color: context.palette.textDeep,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
