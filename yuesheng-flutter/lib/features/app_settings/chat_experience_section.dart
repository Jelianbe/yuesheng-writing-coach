// ─────────────────────────────────────────────────────────────
// chat_experience_section — 设置页「对话体验」区块
//
// T-20261213-07 D 方案 v2：空会话首屏建议提示词总开关（默认开）。
// 独立成文件以避开 R-019 settings_page 文件行数上限。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_palette.dart';
import '../../providers/quick_prompt_suggestions_enabled_provider.dart';
import '../../theme/app_typography.dart';
import 'widgets/settings_cards.dart';

class ChatExperienceSection extends ConsumerWidget {
  const ChatExperienceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(quickPromptSuggestionsEnabledProvider);
    return SectionCard(
      title: '对话体验',
      child: Material(
        color: Colors.transparent,
        child: SwitchListTile(
          key: const ValueKey('setting_quick_prompt_suggestions'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            '显示首屏建议提示词',
            style: TextStyle(fontSize: 14, color: context.palette.textInk),
          ),
          subtitle: Text('空会话时，在输入框上方显示可以点击的开始话题', style: context.text.caption),
          value: enabled,
          activeTrackColor: context.palette.primary,
          onChanged: (value) => _toggle(context, ref, value),
        ),
      ),
    );
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool value) async {
    final ok = await ref
        .read(quickPromptSuggestionsEnabledProvider.notifier)
        .setEnabled(value);
    if (ok || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('保存失败，已恢复原设置'),
        backgroundColor: context.palette.danger,
      ),
    );
  }
}
