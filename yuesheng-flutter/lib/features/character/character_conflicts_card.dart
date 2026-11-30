// ─────────────────────────────────────────────────────────────
// 跨章两处描述不一致核对卡：只呈现已有记录，不代作者判断或修改。
// 章标只由 chapterSortOrder 经 chapterNoMap 解析，绝不回退旧 chapter 列。
// 唯一动作仅显示轻提示，不持有状态、不访问 Provider / Repository。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../services/conflict_detector.dart';
import '../../theme/app_typography.dart';
import '../../types/character_types.dart';
import '../../utils/chapter_number.dart';

/// 只读证据对照卡；原公开构造契约与组件名保持不变。
class CharacterConflictsCard extends StatelessWidget {
  final List<ConflictObservation> conflicts;

  /// `sortOrder → 展示章号(1 基)`，只解析断言身份载体。
  final Map<int, int> chapterNoMap;

  const CharacterConflictsCard({
    super.key,
    required this.conflicts,
    required this.chapterNoMap,
  });

  @override
  Widget build(BuildContext context) {
    if (conflicts.isEmpty) return const SizedBox.shrink();
    return Card(
      margin: const EdgeInsets.only(top: AppSpacing.md),
      color: context.palette.surfaceWhite,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _CardHeader(count: conflicts.length),
            const SizedBox(height: AppSpacing.md),
            _ReviewItems(conflicts: conflicts, chapterNoMap: chapterNoMap),
            const SizedBox(height: AppSpacing.sm),
            const Align(
              alignment: Alignment.centerRight,
              child: _DeferAction(),
            ),
          ],
        ),
      ),
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final bodyStyle = context.text.body.copyWith(
      color: context.palette.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            '两处描述不一致（$count）',
            style: context.text.title.copyWith(
              color: context.palette.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text('以下为同一人物、同一属性的两处记录。是否冲突、是否有意，由你判断。', style: bodyStyle),
      ],
    );
  }
}

class _ReviewItems extends StatelessWidget {
  const _ReviewItems({required this.conflicts, required this.chapterNoMap});

  final List<ConflictObservation> conflicts;
  final Map<int, int> chapterNoMap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < conflicts.length; i++) ...[
          if (i > 0) const Divider(height: AppSpacing.lg * 2),
          for (final entry in [
            ('来源 A', conflicts[i].orderedValues[0]),
            ('来源 B', conflicts[i].orderedValues[1]),
          ].indexed) ...[
            if (entry.$1 > 0) const SizedBox(height: AppSpacing.md),
            _ConflictSourcePanel(
              sourceLabel: entry.$2.$1,
              assertion: entry.$2.$2,
              chapterNoMap: chapterNoMap,
            ),
          ],
        ],
      ],
    );
  }
}

class _ConflictSourcePanel extends StatelessWidget {
  const _ConflictSourcePanel({
    required this.sourceLabel,
    required this.assertion,
    required this.chapterNoMap,
  });

  final String sourceLabel;
  final CharacterAssertion assertion;
  final Map<int, int> chapterNoMap;

  @override
  Widget build(BuildContext context) {
    final chapter = chapterLabel(chapterNoMap, assertion.chapterSortOrder);
    final captionStyle = context.text.caption.copyWith(
      color: context.palette.textSecondary,
    );
    final labelStyle = context.text.subBody.copyWith(
      color: context.palette.textSecondary,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: context.palette.surface,
          border: Border.all(color: context.palette.border),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(sourceLabel, style: labelStyle),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('属性：${assertion.attribute}', style: captionStyle),
            const SizedBox(height: AppSpacing.xs),
            Text(
              assertion.value,
              style: context.text.title.copyWith(
                color: context.palette.textInk,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              chapter == null ? '章标未记录。' : '章标：$chapter',
              style: captionStyle,
            ),
            const SizedBox(height: AppSpacing.sm),
            _EvidenceBlock(
              assertion: assertion,
              hasChapterLocation: chapter != null,
            ),
          ],
        ),
      ),
    );
  }
}

class _EvidenceBlock extends StatelessWidget {
  const _EvidenceBlock({
    required this.assertion,
    required this.hasChapterLocation,
  });

  final CharacterAssertion assertion;
  final bool hasChapterLocation;

  @override
  Widget build(BuildContext context) {
    final evidence = assertion.evidence;
    final hasEvidence = evidence != null && evidence.trim().isNotEmpty;
    final captionStyle = context.text.caption.copyWith(
      color: context.palette.textSecondary,
    );
    final bodyStyle = context.text.body.copyWith(
      color: context.palette.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasEvidence) ...[
          Text('记录中的证据文本', style: captionStyle),
          const SizedBox(height: AppSpacing.xs),
        ],
        Text(
          hasEvidence ? evidence : '当前记录中未附证据文本。',
          style: hasEvidence
              ? context.text.body.copyWith(color: context.palette.textBody)
              : bodyStyle,
        ),
        if (!hasChapterLocation) ...[
          const SizedBox(height: AppSpacing.xs),
          Text('本条未带可定位原文。', style: bodyStyle),
        ],
      ],
    );
  }
}

class _DeferAction extends StatelessWidget {
  const _DeferAction();

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      onPressed: () {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('已暂不处理，未修改任何记录。')));
      },
      child: Semantics(hint: '不会修改人物设定或正文', child: const Text('暂不处理')),
    );
  }
}
