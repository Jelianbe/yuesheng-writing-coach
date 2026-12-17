// ─────────────────────────────────────────────────────────────
// quick_prompt_suggestions — 空会话首屏建议卡区 + 全部建议底部抽屉
//
// 规格见 T-20261213-07 D 方案 v2 报批稿 §4：
//   · 首屏 2×2 四卡：上排 2 条新手入口（N0），下排 2 条技法请求
//   · 右侧「全部建议 ›」打开底部抽屉看全量 12 条（两类分区）
//   · 点卡片只回调文本，由宿主接 teaching.handleSend；本组件不触库/不触 prompt
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../theme/app_typography.dart';
import 'quick_prompt_catalog.dart';

class QuickPromptSuggestions extends StatelessWidget {
  final ValueChanged<String> onSend;

  const QuickPromptSuggestions({super.key, required this.onSend});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        const SizedBox(height: AppSpacing.sm),
        _buildFeaturedGrid(context),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          kQuickPromptHeader,
          style: context.text.subBody.copyWith(
            color: context.palette.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
        TextButton(
          key: const ValueKey('quick_prompt_all'),
          onPressed: () => _openAllSheet(context),
          style: TextButton.styleFrom(
            foregroundColor: context.palette.primary,
            minimumSize: const Size(0, 32),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12),
          ),
          child: const Text('$kQuickPromptAllEntry ›'),
        ),
      ],
    );
  }

  Widget _buildFeaturedGrid(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildRow(context, kFeaturedQuickPrompts[0], kFeaturedQuickPrompts[1]),
        const SizedBox(height: AppSpacing.sm),
        _buildRow(context, kFeaturedQuickPrompts[2], kFeaturedQuickPrompts[3]),
      ],
    );
  }

  Widget _buildRow(BuildContext context, QuickPrompt left, QuickPrompt right) {
    return Row(
      children: [
        Expanded(
          child: _PromptCard(
            prompt: left,
            keyPrefix: 'quick_prompt_',
            onSend: onSend,
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _PromptCard(
            prompt: right,
            keyPrefix: 'quick_prompt_',
            onSend: onSend,
          ),
        ),
      ],
    );
  }

  void _openAllSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.palette.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (sheetContext) => _AllSuggestionsSheet(
        onSend: (text) {
          Navigator.of(sheetContext).pop();
          onSend(text);
        },
      ),
    );
  }
}

class _PromptCard extends StatelessWidget {
  final QuickPrompt prompt;
  final String keyPrefix;
  final ValueChanged<String> onSend;

  const _PromptCard({
    required this.prompt,
    required this.keyPrefix,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final isStarter = prompt.category == QuickPromptCategory.starter;
    final palette = context.palette;
    final bgColor = isStarter ? palette.primarySoft : palette.surfaceWhite;
    final textColor = isStarter ? palette.primary : palette.textPrimary;
    final borderColor = isStarter
        ? palette.primary.withValues(alpha: 0.22)
        : palette.borderSoft;
    return Semantics(
      button: true,
      label: prompt.text,
      child: SizedBox(
        height: 58,
        child: Material(
          color: bgColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: borderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('$keyPrefix${prompt.id}'),
            onTap: () => onSend(prompt.text),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  prompt.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.25,
                    color: textColor,
                    fontWeight: isStarter ? FontWeight.w500 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AllSuggestionsSheet extends StatelessWidget {
  final ValueChanged<String> onSend;

  const _AllSuggestionsSheet({required this.onSend});

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.7;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSheetHeader(context),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSectionTitle(context, kStarterSectionTitle),
                    const SizedBox(height: AppSpacing.sm),
                    _PromptGrid(
                      items: kStarterQuickPrompts,
                      keyPrefix: 'quick_prompt_sheet_',
                      onSend: onSend,
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    _buildSectionTitle(context, kTechniqueSectionTitle),
                    const SizedBox(height: AppSpacing.sm),
                    _PromptGrid(
                      items: kTechniqueQuickPrompts,
                      keyPrefix: 'quick_prompt_sheet_',
                      onSend: onSend,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSheetHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: context.palette.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            kQuickPromptSheetTitle,
            style: context.text.title.copyWith(
              fontSize: 16,
              color: context.palette.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Text(
      title,
      style: context.text.subBody.copyWith(
        color: context.palette.textSecondary,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _PromptGrid extends StatelessWidget {
  final List<QuickPrompt> items;
  final String keyPrefix;
  final ValueChanged<String> onSend;

  const _PromptGrid({
    required this.items,
    required this.keyPrefix,
    required this.onSend,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: AppSpacing.sm));
      final left = items[i];
      final right = i + 1 < items.length ? items[i + 1] : null;
      rows.add(
        Row(
          children: [
            Expanded(
              child: _PromptCard(
                prompt: left,
                keyPrefix: keyPrefix,
                onSend: onSend,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: right == null
                  ? const SizedBox.shrink()
                  : _PromptCard(
                      prompt: right,
                      keyPrefix: keyPrefix,
                      onSend: onSend,
                    ),
            ),
          ],
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }
}
