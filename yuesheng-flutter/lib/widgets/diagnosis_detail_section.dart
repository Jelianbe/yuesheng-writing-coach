// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSection — 症候详情块（C1-4 第 2 批拆出）
//
// 从 diagnosis_card.dart 整块切出：每症候一条，左严重度色条 +
// 名称 chip / 为什么 / 形态 / 对读者影响 / 趋势 / 证据原文。
// 本批只位移：入参沿用既有 widget 既有入参，不放宽、不新增回调；
// 不改行为 / 文案 / 判据 / 钉值。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../theme/app_typography.dart';
import '../services/message_card_service.dart';
import '../services/syndrome_registry.dart';
import '../services/syndrome_tracker.dart';
import 'diagnosis_card_support.dart';

/// T-20261021-01：形态结构标记 → 中文名（卡片侧映射，卡 §三规则 3）。
///
/// 英文真源在 `teaching_types.dart` 的 `kFormStructures` /
/// `normalizeFormStructure`（DB CHECK 约束与归一化口径）——**不动真源**，
/// 只在此加展示层中文名 ⇒ 零 R-027。
const Map<String, String> _kFormStructureLabels = {
  'expository': '论文式',
  'interruption': '打断',
  'narrative': '叙事流内',
};

class SyndromeBlock extends StatefulWidget {
  final DiagnosisSyndromeCard syndrome;

  /// 跨轮次追踪（可能为 null：新症候无历史/加载失败时不显示趋势行）
  final SyndromeTracked? tracked;

  /// ADR-C132 批3（anchor_ack）：已确认指认的证据集合 + 确认回调
  ///（null = 无诊断上下文，不渲染确认入口）。
  final Set<String> acknowledgedEvidence;
  final ValueChanged<String>? onAcknowledgeEvidence;

  const SyndromeBlock({
    super.key,
    required this.syndrome,
    this.tracked,
    this.acknowledgedEvidence = const {},
    this.onAcknowledgeEvidence,
  });

  @override
  State<SyndromeBlock> createState() => _SyndromeBlockState();
}

class _SyndromeBlockState extends State<SyndromeBlock> {
  /// 证据原文展开状态（点击「展开证据」切换）。
  bool _evidenceExpanded = false;

  @override
  Widget build(BuildContext context) {
    final cfg = severityConfigFor(context.palette, widget.syndrome.severity);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 左侧严重度色条
        Container(
          width: 4,
          height: 44,
          decoration: BoxDecoration(
            color: cfg.bgColor,
            borderRadius: BorderRadius.circular(AppRadius.xs),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildNameChip(cfg),
              const SizedBox(height: 8),
              _buildWhyRow(),
              // T-20261021-01：形态行（症候级）。置于「为什么」之后、
              // 「对读者」之前——先讲为何判定，再讲它成什么形态，
              // 最后讲读者体验（卡 §三落点）。
              _buildFormRow(),
              // W-49：对读者的影响（症候级）。紧跟「为什么 / 形态」——
              // 先讲问题为何成立、成什么形态，
              // 再讲它让读者体验到什么，最后给证据原文。
              _buildReaderImpactRow(),
              _buildTrendRow(),
              const SizedBox(height: 4),
              _buildEvidenceRow(),
            ],
          ),
        ),
      ],
    );
  }

  /// 症候名小 chip（R-019 清偿：批次 N10 由 build 拆出，为「为什么」行腾额）。
  /// 若该症候有「量」维度标签（诊断维度改进方案 §2.1），在名后追加小徽章。
  Widget _buildNameChip(SeverityConfig cfg) {
    final qty = quantityTagOf(widget.syndrome.syndromeId);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: cfg.bgColor,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            widget.syndrome.name,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cfg.textColor,
            ),
          ),
        ),
        if (qty != null) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: 1,
            ),
            decoration: BoxDecoration(
              border: Border.all(color: cfg.textColor.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Text(
              qty.label,
              style: TextStyle(
                fontSize: 10,
                color: cfg.textColor.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 教学解释行（批次 N10）：`syndromes[].explanation` —— 该症候
  /// **为什么被判定存在**（AI 定义为「问题描述 + 判断理由」）。
  ///
  /// 该字段此前从未进入卡片 payload，故恒不渲染；接线后**默认展示、不需额外点击**，
  /// 与同块内「证据」行（指出位置）共同构成用户诉求的「指出位置 + 为什么」。
  /// null / 空串时不渲染（数据诚实：不编造理由）。
  ///
  /// 视觉提档（批次 N11，2026-09-18）：原与「证据」正文**同级同色**
  /// （`caption` = 12px + textSecondary）⇒ 独立验证判断「长卡片里易被当作
  /// 辅助说明略过，有重演『接出来了但用户仍不看』的风险」。
  /// 现提为 13px + `textDeep`（深青）+ `height: 1.5`，成为症候块内的**视觉次强项**
  /// （仅弱于严重度 chip），且 13px 与本卡片既有次级档一致
  /// （header meta / 改写建议 / 本文件 1087 行的 13px textDeep 散文行）。
  Widget _buildWhyRow() {
    final why = widget.syndrome.explanation?.trim();
    if (why == null || why.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            CardText.whyLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            why,
            style: context.text.subBody.copyWith(
              color: context.palette.textDeep,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// T-20261021-01：形态行（症候级）——成段事实条数 + 结构标记。
  ///
  /// 两字段**均非空**才渲染：形态是双要素（组合⑤），缺一即无形态证据
  /// （数据诚实：不编造）。位置口径（卡 §三）：「为什么」之后、
  /// 「对读者」之前——先讲为何判定，再讲它成什么形态，最后讲读者体验。
  ///
  /// 中文映射见 [_kFormStructureLabels]（卡片侧常量）：英文真源
  /// （`kFormStructures` / `normalizeFormStructure`）与 DB CHECK 约束不动
  /// ⇒ 零 R-027。两字段是**结构化数据**（int + 枚举），不是 AI 的话
  /// ⇒ 可渲染为结构化标签，不适用 R-009「不替用户改写」。
  Widget _buildFormRow() {
    final count = widget.syndrome.formFactCount;
    final structure = widget.syndrome.formStructure;
    if (count == null || structure == null) return const SizedBox.shrink();
    final structureLabel = _kFormStructureLabels[structure];
    // 兜底：越界枚举（理论上游已归一，此处防直接构造的未归一 DTO）
    // ⇒ 不渲染、不抛、不编造。
    if (structureLabel == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            CardText.formLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(width: 4),
          // Flexible：长结构名 + 大计数在窄屏可换行，不溢出。
          Flexible(
            child: Text(
              '$structureLabel · $count 条成段事实',
              style: context.text.subBody.copyWith(
                color: context.palette.textDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// W-49：该症候「对读者的影响」行。空 ⇒ [SizedBox.shrink]（不占位、不编造）。
  ///
  /// 80 字截断（比轮次级 200 更紧）：症候块里经常有 3–5 条，逐条长段落会把
  /// 卡片撑高到需要滚动才能看完一轮诊断。截断而非改写（R-009）。
  Widget _buildReaderImpactRow() {
    final impact = widget.syndrome.readerImpact?.trim();
    if (impact == null || impact.isEmpty) return const SizedBox.shrink();
    final text = impact.length <= 80 ? impact : '${impact.substring(0, 80)}…';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            CardText.readerImpactLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: context.text.subBody.copyWith(
              color: context.palette.textDeep,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// 趋势行：仅 improving/worsening 显示（stable 不制造噪音；
  /// 诚实派生自跨轮次严重度差分，无数据时不显示）。
  Widget _buildTrendRow() {
    final tracked = widget.tracked;
    if (tracked == null) return const SizedBox.shrink();
    final (icon, text, color) = switch (tracked.trend) {
      'improving' => ('↗', '较上次诊断好转', context.palette.primary),
      'worsening' => ('↘', '较上次诊断加重', context.palette.danger),
      _ => (null, null, null),
    };
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            icon!,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(width: 3),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// 证据行：无证据 / 有原文可展开 / 仅计数（旧数据无原文时如实展示）。
  Widget _buildEvidenceRow() {
    final evidence = widget.syndrome.evidence;
    final count = widget.syndrome.evidenceCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 证据
        Text(
          CardText.evidenceLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        if (count == 0)
          Text(CardText.noEvidence, style: context.text.caption)
        else if (evidence.isNotEmpty)
          _buildEvidenceToggle(evidence, count)
        else
          // 旧版数据仅有计数、无证据原文：不承诺可查看（批次80 M1 教训延续）
          Text(
            '（共 $count 处证据）',
            style: TextStyle(
              fontSize: 12,
              color: context.palette.textDeep,
              fontStyle: FontStyle.italic,
            ),
          ),
        if (_evidenceExpanded && evidence.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final e in evidence)
            _EvidenceQuote(
              text: e,
              // T-20261215-02 · B 方案：未核引文标灰 + 标注「未在正文核实」；
              // 未测 / 旧行 ⇒ 显示同现状。
              unverified: widget.syndrome.unverifiedEvidence.contains(e),
              // ADR-C132 批3（anchor_ack）：确认指认 = 学员确认教练
              // 指认的片段位置（埋点；无诊断上下文时静默不可用）。
              acknowledged: widget.acknowledgedEvidence.contains(e),
              onAcknowledge: widget.onAcknowledgeEvidence == null
                  ? null
                  : () => widget.onAcknowledgeEvidence!(e),
            ),
          _buildFalseBoundaryHint(),
        ],
      ],
    );
  }

  /// E-5：误判边界提示——manual 已有例外情况条款，本条把人工边界延伸到 UI，
  /// 告诉学员刻意的写作手法可能不适用此条诊断。
  Widget _buildFalseBoundaryHint() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        '若此处是你刻意的写作手法（如重复表现人物语气），此条可忽略。',
        style: context.text.caption.copyWith(
          color: context.palette.textTertiary,
          fontSize: 11,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }

  /// 证据展开/收起开关（有原文时显示可点击入口）。
  Widget _buildEvidenceToggle(List<String> evidence, int count) {
    return GestureDetector(
      onTap: () => setState(() => _evidenceExpanded = !_evidenceExpanded),
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _evidenceExpanded ? '▾ 收起证据（$count 处）' : '▸ 展开证据（$count 处）',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.primary,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.keyboard_arrow_down,
            size: 14,
            color: context.palette.primary,
          ),
        ],
      ),
    );
  }
}

/// 证据原文引用块：左侧竹青色竖线 + 斜体弱色文本。
/// ADR-C132 批3（anchor_ack）：可选「确认指认」动作（学员确认教练
/// 指认的片段 → 埋点；已确认态显示勾选，不重复记录）。
class _EvidenceQuote extends StatelessWidget {
  final String text;
  final bool unverified;
  final bool acknowledged;
  final VoidCallback? onAcknowledge;

  const _EvidenceQuote({
    required this.text,
    this.unverified = false,
    this.acknowledged = false,
    this.onAcknowledge,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 16,
            margin: const EdgeInsets.only(top: 2, right: 8),
            decoration: BoxDecoration(
              color: context.palette.primary,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
          ),
          Expanded(
            child: Text(
              unverified ? '$text 未在正文核实' : text,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: unverified
                    ? context.palette.textTertiary
                    : context.palette.textDeep,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          if (onAcknowledge != null) ...[
            const SizedBox(width: 8),
            _buildAcknowledgeAction(context),
          ],
        ],
      ),
    );
  }

  /// R-019 拆出：「确认指认」动作（未确认态可点；已确认态显示勾选，不重复记录）。
  Widget _buildAcknowledgeAction(BuildContext context) {
    return InkWell(
      onTap: acknowledged ? null : onAcknowledge,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: acknowledged
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle,
                    size: 14,
                    color: context.palette.primary,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '已确认',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.palette.primary,
                    ),
                  ),
                ],
              )
            : Text(
                '确认指认',
                style: TextStyle(fontSize: 11, color: context.palette.primary),
              ),
      ),
    );
  }
}
