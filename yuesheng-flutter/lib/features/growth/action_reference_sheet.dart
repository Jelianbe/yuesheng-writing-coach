// ─────────────────────────────────────────────────────────────
// ActionReferenceSheet — 训练动作正文弹层（T-20261202-04 落点 = 甲 · chip 弹层）
//
// ★ 纯展示：只读 kActionLearnerNotes，不改内容、不写库、不发网络请求。
// ★ 六段齐全（一句话 / 什么时候用 / 怎么做 / 做到什么程度算过 / 别做成这样 /
//   一次多久）；正文**不用 maxLines**，靠弹层内滚，不靠截断。
// ★ 不给通路：本弹层不提供「回写作页 / 带这条进练习」入口 ——
//   PracticeChoice 无动作字段，startPractice 会覆盖唯一 activePracticeTask 槽
//   且不落库（会顶掉教练派的练习），见 T-20261202-04 §2 裁定。
// ★ 桥接句（症候 → 动作，≤20 汉字）内容层未定稿 ⇒ **留空不渲染**（舰长 2026-12-02 批）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../services/action_learner_notes.dart';
import '../../services/skill_registry.dart' show actionNameOf;
import '../../services/syndrome_registry.dart' show syndromeNameFor;

/// 打开动作正文弹层。页面侧只需一行调用。
///
/// [syndromeId] 是学员进入时所处的症候，留给桥接句用（当前不渲染）。
Future<void> showActionReferenceSheet(
  BuildContext context,
  String actionId, [
  String? syndromeId,
]) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.palette.background,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) =>
        ActionReferenceSheet(actionId: actionId, syndromeId: syndromeId),
  );
}

/// 动作正文弹层。高度 = min(内容, 屏高 × 0.8)，超出走内滚（不截断）。
class ActionReferenceSheet extends StatelessWidget {
  final String actionId;
  final String? syndromeId;

  const ActionReferenceSheet({
    super.key,
    required this.actionId,
    this.syndromeId,
  });

  @override
  Widget build(BuildContext context) {
    final note = actionLearnerNoteOf(actionId);
    final title = actionNameOf(actionId) ?? '训练动作';
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: context.palette.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          _buildHeader(context, title),
          if (note == null)
            Flexible(child: _buildMissing(context))
          else
            Flexible(child: _buildBody(context, note)),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, String title) {
    return SizedBox(
      height: 48,
      child: Padding(
        padding: const EdgeInsets.only(left: 20, right: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: context.palette.textPrimary,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 20),
              color: context.palette.textSecondary,
              tooltip: '关闭',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      ),
    );
  }

  /// 缺正文兜底：与 chip 用同一判据（无正文就不给可点外观），此处只防「有名无文」
  Widget _buildMissing(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      child: Text(
        '这条动作的说明还没写好。',
        style: TextStyle(
          fontSize: 14,
          height: 1.6,
          color: context.palette.textSecondary,
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, ActionLearnerNote note) {
    final primary = primarySyndromeIdsOf(note.id);
    final secondary = secondarySyndromeIdsOf(note.id);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildOneLine(context, note.oneLine),
          const SizedBox(height: 16),
          _buildWhen(context, primary, secondary),
          const SizedBox(height: 16),
          _buildSection(context, '怎么做', _buildSteps(context, note.howTo)),
          const SizedBox(height: 12),
          _buildSection(
            context,
            '做到什么程度算过',
            _emphasized(context, note.passCriteria),
          ),
          const SizedBox(height: 12),
          _buildSection(
            context,
            '别做成这样',
            _emphasized(context, note.antiPattern),
          ),
          const SizedBox(height: 12),
          _buildSection(
            context,
            '一次多久',
            Text(
              note.duration,
              style: TextStyle(
                fontSize: 14,
                height: 1.6,
                color: context.palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOneLine(BuildContext context, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 15,
        height: 1.55,
        fontWeight: FontWeight.w600,
        color: context.palette.primaryDeep,
      ),
    );
  }

  Widget _buildSteps(BuildContext context, List<String> steps) {
    final style = TextStyle(
      fontSize: 14,
      height: 1.6,
      color: context.palette.textPrimary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 20,
                  child: Text(
                    '${i + 1}.',
                    style: style.copyWith(color: context.palette.textTertiary),
                  ),
                ),
                Expanded(child: _emphasized(context, steps[i])),
              ],
            ),
          ),
      ],
    );
  }

  /// 什么时候用：专门治（≤3，首行）+ 也能用在（其余全部，派生，不手写）
  Widget _buildWhen(
    BuildContext context,
    List<String> primary,
    List<String> secondary,
  ) {
    final total = primary.length + secondary.length;
    final names = <String>[
      for (final id in primary) syndromeNameFor(id) ?? '',
      for (final id in secondary) syndromeNameFor(id) ?? '',
    ].where((n) => n.isNotEmpty).toList();
    return _buildSection(
      context,
      '什么时候用',
      Text(
        '${names.join('、')}（共 $total 条）',
        style: TextStyle(
          fontSize: 14,
          height: 1.6,
          color: context.palette.textPrimary,
        ),
      ),
    );
  }

  Widget _buildSection(BuildContext context, String title, Widget child) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: context.palette.surface,
          border: Border.all(color: context.palette.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: context.palette.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }

  /// 正文里的 `**强调**` → 粗体（内容层定稿带标记，展示层解析，不改原文）
  Widget _emphasized(BuildContext context, String text) {
    final base = TextStyle(
      fontSize: 14,
      height: 1.6,
      color: context.palette.textPrimary,
    );
    final parts = text.split('**');
    if (parts.length == 1) return Text(text, style: base);
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < parts.length; i++)
            if (parts[i].isNotEmpty)
              TextSpan(
                text: parts[i],
                style: i.isOdd
                    ? const TextStyle(fontWeight: FontWeight.w700)
                    : null,
              ),
        ],
      ),
      style: base,
    );
  }
}
