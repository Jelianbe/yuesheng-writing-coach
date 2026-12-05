# -*- coding: utf-8 -*-
"""P1-6：sections 追加 _openSelfPractice 函数。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
d = open(p, encoding="utf-8").read()

if "_openSelfPractice" in d:
    print("already present")
    sys.exit(0)

FN = (
    "\n"
    "/// P1-6：打开自主练习选择器并启动练习。\n"
    "/// 反向漏斗：症候仅列当前活跃问题（chatState.activeProblems），\n"
    "/// 不铺全量症候表，避免 overwhelm。\n"
    "void _openSelfPractice(\n"
    "  BuildContext context,\n"
    "  WidgetRef ref,\n"
    "  List<ActiveProblemView> problems,\n"
    ") {\n"
    "  final syndromes = [\n"
    "    for (final p in problems)\n"
    "      PracticeSyndromeOption(id: p.syndromeId, name: p.syndromeName),\n"
    "  ];\n"
    "  PracticeLauncherSheet.show(\n"
    "    context,\n"
    "    syndromes: syndromes,\n"
    "    onStart: (choice) {\n"
    "      final typeText = kPracticeTypeText[choice.taskType] ?? choice.taskType;\n"
    "      final name = choice.syndromeName ?? '当前问题';\n"
    "      ref\n"
    "          .read(practiceStoreProvider.notifier)\n"
    "          .startPractice(\n"
    "            PracticeTask(\n"
    "              syndromeId: choice.syndromeId,\n"
    "              syndromeName: choice.syndromeName,\n"
    "              taskDescription: '针对「$name」完成一段$typeText练习',\n"
    "              taskGoal: '对照评估标准完成写作练习',\n"
    "              taskType: choice.taskType,\n"
    "              difficulty: choice.difficulty,\n"
    "            ),\n"
    "          );\n"
    "    },\n"
    "  );\n"
    "}\n"
)
d += FN
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK fn")
