# -*- coding: utf-8 -*-
"""P1-6：chat_welcome 加 onSelfPractice 按钮。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_welcome.dart"
text = open(p, encoding="utf-8").read()

A = "class ChatWelcome extends StatelessWidget {\n  const ChatWelcome({super.key, this.onStartWriting});\n\n  /// 批次62：空态行动引导——「去书架写一写」回调（null 时不显示按钮）\n  final VoidCallback? onStartWriting;"
N = (
    "class ChatWelcome extends StatelessWidget {\n"
    "  const ChatWelcome({super.key, this.onStartWriting, this.onSelfPractice});\n\n"
    "  /// 批次62：空态行动引导——「去书架写一写」回调（null 时不显示按钮）\n"
    "  final VoidCallback? onStartWriting;\n"
    "  /// P1-6：空态行动引导——「自主练习」回调（null 时不显示按钮）\n"
    "  final VoidCallback? onSelfPractice;\n"
)
assert text.count(A) == 1, text.count(A)
text = text.replace(A, N)

A2 = "            if (onStartWriting != null) ...[\n              const SizedBox(height: AppSpacing.lg),\n              FilledButton(\n                onPressed: onStartWriting,\n                style: FilledButton.styleFrom(\n                  backgroundColor: AppColors.primary,\n                  foregroundColor: AppColors.onPrimary,\n                ),\n                child: const Text('去书架写一写'),\n              ),\n            ],"
N2 = (
    "            if (onStartWriting != null) ...[\n"
    "              const SizedBox(height: AppSpacing.lg),\n"
    "              FilledButton(\n"
    "                onPressed: onStartWriting,\n"
    "                style: FilledButton.styleFrom(\n"
    "                  backgroundColor: AppColors.primary,\n"
    "                  foregroundColor: AppColors.onPrimary,\n"
    "                ),\n"
    "                child: const Text('去书架写一写'),\n"
    "              ),\n"
    "            ],\n"
    "            // P1-6：自主练习入口（学员自选症候 × 类型 × 难度）\n"
    "            if (onSelfPractice != null) ...[\n"
    "              const SizedBox(height: AppSpacing.sm),\n"
    "              OutlinedButton(\n"
    "                onPressed: onSelfPractice,\n"
    "                style: OutlinedButton.styleFrom(\n"
    "                  foregroundColor: AppColors.primary,\n"
    "                  side: const BorderSide(color: AppColors.primary),\n"
    "                ),\n"
    "                child: const Text('自主练习'),\n"
    "              ),\n"
    "            ],"
)
assert text.count(A2) == 1, text.count(A2)
text = text.replace(A2, N2)
open(p, "w", encoding="utf-8", newline="\n").write(text)
print("OK chat_welcome")
