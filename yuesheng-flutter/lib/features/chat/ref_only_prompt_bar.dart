// ─────────────────────────────────────────────────────────────
// ref_only_prompt_bar — 「只引用没说话」三选一按钮行（ephemeral，不落库）
//
// 命中 send_precheck.refOnly 时在消息区就地出三选一：整本诊断 / 只看某章 / 先聊聊。
// 只给动作入口，不给判词、不评好坏；按钮文案不含任何固定故障话术。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../theme/app_typography.dart';

/// 「只引用没说话」三选一按钮行。
class RefOnlyPromptBar extends StatelessWidget {
  /// 整本诊断：起现有范围诊断。
  final VoidCallback onStartRange;

  /// 只看某章：弹章节选择器。
  final VoidCallback onPickChapter;

  /// 先聊聊：原文按纯聊天直发。
  final VoidCallback onChatPlain;

  const RefOnlyPromptBar({
    super.key,
    required this.onStartRange,
    required this.onPickChapter,
    required this.onChatPlain,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '你只引用了作品，想先做什么？',
            style: context.text.subBody.copyWith(
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: _ActionButton(
                  label: '整本诊断',
                  onTap: onStartRange,
                  primary: true,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _ActionButton(
                  label: '只看某章',
                  onTap: onPickChapter,
                  primary: false,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _ActionButton(
                  label: '先聊聊',
                  onTap: onChatPlain,
                  primary: false,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool primary;

  const _ActionButton({
    required this.label,
    required this.onTap,
    required this.primary,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: 40,
      child: primary
          ? FilledButton(
              onPressed: onTap,
              style: FilledButton.styleFrom(
                backgroundColor: palette.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
              child: Text(
                label,
                style: context.text.body.copyWith(
                  color: palette.onPrimary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            )
          : OutlinedButton(
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.primary,
                side: BorderSide(color: palette.borderSoft),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
              child: Text(
                label,
                style: context.text.body.copyWith(
                  color: palette.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
    );
  }
}
