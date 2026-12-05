# -*- coding: utf-8 -*-
"""P1-6：sections 接入自主练习入口。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
text = open(p, encoding="utf-8").read()

# 1. ChatWelcome 传 onSelfPractice
A = "      emptyWidget: Center(\n        child: ChatWelcome(\n          onStartWriting: () => context.go(AppRoutes.bookshelf),\n        ),\n      ),"
N = (
    "      emptyWidget: Center(\n"
    "        child: ChatWelcome(\n"
    "          onStartWriting: () => context.go(AppRoutes.bookshelf),\n"
    "          // P1-6：自主练习入口（自选症候 × 类型 × 难度）\n"
    "          onSelfPractice: () => _openSelfPractice(context, ref, chatState.activeProblems),\n"
    "        ),\n"
    "      ),"
)
assert text.count(A) == 1, text.count(A)
text = text.replace(A, N)

# 2. imports
if "practice_launcher.dart" not in text:
    for a in ["import 'message_list.dart';", "import 'practice_launcher.dart';"]:
        if a in text:
            break
    else:
        A2 = "import 'message_list.dart';"
        assert text.count(A2) == 1
        text = text.replace(A2, A2 + "\nimport 'practice_launcher.dart';")

if "practice_providers.dart" not in text:
    A3 = "import '../providers/practice_providers.dart';"
    if text.count(A3) != 1:
        A3 = "import '../providers/app_providers.dart';"
    assert text.count(A3) == 1
    text = text.replace(A3, A3 + "\nimport '../providers/practice_providers.dart';")

# 3. 私有函数（文件尾追加）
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
text += FN

# ActiveProblemView 类型需要 diagnosis_repository import？检查
if "diagnosis_repository" not in text:
    A4 = "import '../data/repositories/session_repository.dart';"
    if text.count(A4) == 1:
        text = text.replace(A4, A4 + "\nimport '../data/repositories/diagnosis_repository.dart';")
    else:
        # 找任意 ../data/ import
        import re
        m = re.search(r"import '../data/[^']+';", text)
        if m:
            text = text.replace(m.group(0), m.group(0) + "\nimport '../data/repositories/diagnosis_repository.dart';")
        else:
            print("FAIL data import"); sys.exit(1)

open(p, "w", encoding="utf-8", newline="\n").write(text)
print("OK sections")
