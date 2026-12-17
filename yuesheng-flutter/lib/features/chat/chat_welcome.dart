// ─────────────────────────────────────────────────────────────
// ChatWelcome — 欢迎态（缺口清单第 5 项）
// 现行真源：本文件（AGENTS.md §2 代际纪律：yuesheng-flutter/ 为唯一真源）
// 代际溯源：复刻自 RN 一代 yuesheng-android/src/components/chat/ChatWelcome.tsx
// 结构（头像已于精简批次移除）：
//   - 标题「你好，我是月笙」
//   - 副标题「你的专属写作教练，随时帮你诊断和提升写作」
// 显示条件：messages.length === 0 时显示
// 代际注释仅作历史档案，不构成现行规格；行为以此文件为准
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../theme/app_typography.dart';
import '../../config/app_palette.dart';
import 'quick_prompt_suggestions.dart';

const String _welcomeTitle = '你好，我是月笙';
const String _welcomeSubtitle = '你的专属写作教练，随时帮你诊断和提升写作';

class ChatWelcome extends StatelessWidget {
  const ChatWelcome({
    super.key,
    this.onStartWriting,
    this.onSelfPractice,
    this.onQuickPrompt,
  });

  /// 批次62：空态行动引导——「去书架写一写」回调（null 时不显示按钮）
  final VoidCallback? onStartWriting;

  /// P1-6：空态行动引导——「自主练习」回调（null 时不显示按钮）
  final VoidCallback? onSelfPractice;

  /// T-20261213-07 D 方案：首屏建议卡发送回调（null 时不渲染建议区）。
  final ValueChanged<String>? onQuickPrompt;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xl,
          vertical: AppSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // UI-AUDIT：走 AppTextStyles 令牌（titleLg=18/w600，空态主文字）
            // 头像：早期「精简」批次已移除（chat_welcome_test 锚定），
            // 恢复作 P2 提案待定案（对齐 RN 真源，见 UI-AUDIT 报告 §3）
            Text(_welcomeTitle, style: context.text.titleLg),
            const SizedBox(height: AppSpacing.sm),
            // UI-AUDIT：副标题改 body（14/textSecondary，对比度 4.68:1 达标；
            // 原 textTertiary 3.23:1 < 4.5:1，14px 正文不达 WCAG AA）
            Text(
              _welcomeSubtitle,
              textAlign: TextAlign.center,
              style: context.text.body,
            ),
            _buildActions(context),
            if (onQuickPrompt != null) ...[
              const SizedBox(height: AppSpacing.lg),
              QuickPromptSuggestions(onSend: onQuickPrompt!),
            ],
          ],
        ),
      ),
    );
  }

  /// 空态行动按钮（批次62「去书架」+ P1-6「自主练习」；
  /// ADR-C122 卡片墙退役后不再有微任务按钮）。
  Widget _buildActions(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onStartWriting != null) ...[
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            onPressed: onStartWriting,
            style: FilledButton.styleFrom(
              backgroundColor: context.palette.primary,
              foregroundColor: context.palette.onPrimary,
            ),
            child: const Text('去书架写一写'),
          ),
        ],
        if (onSelfPractice != null) ...[
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            onPressed: onSelfPractice,
            style: OutlinedButton.styleFrom(
              foregroundColor: context.palette.primary,
              side: BorderSide(color: context.palette.primary),
            ),
            child: const Text('自主练习'),
          ),
        ],
      ],
    );
  }
}
