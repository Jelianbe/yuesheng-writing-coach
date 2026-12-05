# -*- coding: utf-8 -*-
"""P1-6：PracticeTask 加 taskType/difficulty。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\practice_providers.dart"
text = open(p, encoding="utf-8").read()

A = "class PracticeTask {\n  final String? syndromeId;\n  final String? syndromeName;\n  final String taskDescription;\n  final String taskGoal;\n\n  const PracticeTask({\n    this.syndromeId,\n    this.syndromeName,\n    required this.taskDescription,\n    required this.taskGoal,\n  });\n}"
N = (
    "class PracticeTask {\n"
    "  final String? syndromeId;\n"
    "  final String? syndromeName;\n"
    "  final String taskDescription;\n"
    "  final String taskGoal;\n"
    "  // P1-6：自选练习的任务类型（rewrite/analyze/compare/generate）与难度（easy/medium/hard）\n"
    "  // 建议卡快捷开始时透传 AI 建议值；自主练习时来自学员自选。null = 未知/未指定。\n"
    "  final String? taskType;\n"
    "  final String? difficulty;\n\n"
    "  const PracticeTask({\n"
    "    this.syndromeId,\n"
    "    this.syndromeName,\n"
    "    required this.taskDescription,\n"
    "    required this.taskGoal,\n"
    "    this.taskType,\n"
    "    this.difficulty,\n"
    "  });\n}"
)
assert text.count(A) == 1, text.count(A)
text = text.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(text)
print("OK PracticeTask")
