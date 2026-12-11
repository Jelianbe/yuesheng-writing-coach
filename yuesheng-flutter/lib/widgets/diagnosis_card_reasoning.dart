// ─────────────────────────────────────────────────────────────
// diagnosis_card_reasoning — 诊断依据 / 归因 / 根因 / 小结 / 下一步重点区块
// （C1-4 第 3 批下沉）
//
// 从 diagnosis_card.dart 下沉：展开区顶部的归因（焦点理由）+ 根因块 +
// 诊断依据步骤链，以及尾部插槽里的本轮小结块与下一步重点行。
// 这些区块只依赖 widget 既有字段 + BuildContext，不读 State 私有可变成员、
// 不直连仓库。本批只位移：不改行为 / 文案 / 判据 / 钉值。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/teaching_labels.dart';
import '../services/message_card_service.dart';
import '../theme/app_typography.dart';
import 'diagnosis_card_support.dart';
import 'thinking_chain.dart';

// ── 诊断依据区（批次 C：ConfidenceBar + ThinkingChain 竹青化接入）──

/// 展开详情顶部：归因（焦点理由）+ 诊断信心置信条 + 诊断依据步骤链（默认折叠）。
///
/// 批次 N10：`focus_reason` 原埋在「卡片展开 + 诊断依据链展开」两重折叠内，走查实测需 **2 次点击**
/// 才可见（`.ai/reports/2026-09-18-N10-走查.md` §2.8）。现提到展开区首行直接渲染 ⇒ 折叠层数归零（展开卡片即见）。
class DiagnosisReasoningSection extends StatelessWidget {
  final List<DiagnosisSyndromeCard> syndromes;
  final List<String> suggestedActions;
  final String? focusReason;
  final String? rootCauseAnalysis;

  const DiagnosisReasoningSection({
    super.key,
    required this.syndromes,
    required this.suggestedActions,
    this.focusReason,
    this.rootCauseAnalysis,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_focusReasonText != null) ...[
          _focusReasonBlock(context),
          const SizedBox(height: AppSpacing.md),
        ],
        // W-49：根因（整轮问题的成因）。与上方「归因」（为什么选这个焦点）
        // 及症候级「为什么：」（单症候为何被判定）**三者语义不同、并存不覆盖**。
        if (_rootCauseText != null) ...[
          _rootCauseBlock(context),
          const SizedBox(height: AppSpacing.md),
        ],
        ThinkingChain(title: '诊断依据', steps: _diagnosisSteps()),
      ],
    );
  }

  /// W-49：根因块（轮次级）。样式与 [_focusReasonBlock] 同源但**标签不同**，免学员把「整轮成因」误读成「焦点选择理由」。
  Widget _rootCauseBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          CardText.rootCauseLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(_rootCauseText!, style: context.text.caption),
      ],
    );
  }

  /// W-49：根因展示文本（null = 不渲染）。200 字截断，理由同 [_focusReasonText]（R-009 不改写原话）。
  String? get _rootCauseText {
    final raw = rootCauseAnalysis?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 200 ? raw : '${raw.substring(0, 200)}…';
  }

  /// 归因块：本轮教学焦点理由（`teaching_plan.focus_reason`）。语义 = 「为什么**选这个 focus**」
  /// （教学焦点的**选择**理由，非「该症候为何被判定存在」——后者由每症候 `explanation` 承担），
  /// 故独立于「诊断依据」链渲染、不充当链首步（原挂法属语义借用，见走查报告 §2.5）；文案沿用「归因」。
  Widget _focusReasonBlock(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '归因',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(_focusReasonText!, style: context.text.caption),
      ],
    );
  }

  /// focus_reason 的展示文本（null = 不渲染归因步骤）。长度上限 160 字：该字段由 AI 自由生成，
  /// 实测偶有长段落、会撑爆一行 ⇒ 截断而非改写（保留前 160 字加省略号，不做摘要；R-009 不改写原话）。
  String? get _focusReasonText {
    final raw = focusReason?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 160 ? raw : '${raw.substring(0, 160)}…';
  }

  /// 依据链主干 4 步（全部派生自 payload 既有字段，R-019 拆出）。
  List<ThinkingStep> _diagnosisSteps() {
    final syndromes = this.syndromes;
    final totalEvidence = syndromes.fold<int>(
      0,
      (sum, s) => sum + s.evidenceCount,
    );
    final names = syndromes.map((s) => s.name).join('、');
    final severitySummary = syndromes
        .map((s) => '${s.name}（${severityLabel(s.severity)}）')
        .join('；');
    return [
      ThinkingStep(label: '文本分析', detail: '扫描文本，定位 $totalEvidence 处问题片段'),
      ThinkingStep(
        label: '症候匹配',
        detail: syndromes.isEmpty ? '未匹配到已知症候' : '匹配 $names',
      ),
      ThinkingStep(
        label: '各问题相对轻重',
        detail: severitySummary.isEmpty ? '—' : severitySummary,
      ),
      ThinkingStep(
        label: '建议生成',
        detail: '生成 ${suggestedActions.length} 条改写建议',
      ),
    ];
  }
}

/// W-49：本轮小结块（轮次级反馈总结）。null / 空串 ⇒ 不渲染（[_feedbackSummaryText] 已做空态归一）。
class DiagnosisFeedbackSummaryBlock extends StatelessWidget {
  final String? feedbackSummary;

  const DiagnosisFeedbackSummaryBlock({super.key, this.feedbackSummary});

  @override
  Widget build(BuildContext context) {
    final raw = feedbackSummary?.trim();
    if (raw == null || raw.isEmpty) return const SizedBox.shrink();
    final text = raw.length <= 200 ? raw : '${raw.substring(0, 200)}…';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              CardText.feedbackSummaryLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: context.palette.textDeep,
              ),
            ),
            const SizedBox(height: 4),
            Text(text, style: context.text.caption),
          ],
        ),
      ],
    );
  }
}

/// T-20261105-03：下一步重点展示行（null = 不渲染）。截断口径同 [DiagnosisReasoningSection._focusReasonText]。
class DiagnosisNextFocusLine extends StatelessWidget {
  final String? nextFocus;

  const DiagnosisNextFocusLine({super.key, this.nextFocus});

  @override
  Widget build(BuildContext context) {
    final raw = nextFocus?.trim();
    if (raw == null || raw.isEmpty) return const SizedBox.shrink();
    final text = raw.length <= 160 ? raw : '${raw.substring(0, 160)}…';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Text('${CardText.nextFocusLabel}$text', style: context.text.caption),
      ],
    );
  }
}
