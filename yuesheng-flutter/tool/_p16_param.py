# -*- coding: utf-8 -*-
"""P1-6：ChatMessageSection 加 activeProblems 参数并接线。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
d = open(p, encoding="utf-8").read()

# 1. 字段
A = "  final ChatTeachingController teaching;\n  final ChatReferenceController reference;\n  final ChatMessagesController messages;\n\n  const ChatMessageSection({"
N = (
    "  final ChatTeachingController teaching;\n"
    "  final ChatReferenceController reference;\n"
    "  final ChatMessagesController messages;\n"
    "  /// P1-6：活跃问题（自主练习的候选症候，反向漏斗）\n"
    "  final List<ActiveProblemView> activeProblems;\n\n"
    "  const ChatMessageSection({"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

A2 = "    required this.reference,\n    required this.messages,\n  });"
N2 = (
    "    required this.reference,\n"
    "    required this.messages,\n"
    "    required this.activeProblems,\n"
    "  });"
)
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)

# 2. onSelfPractice 用参数 activeProblems
A3 = "          onSelfPractice: () => _openSelfPractice(context, ref, chatState.activeProblems),"
N3 = "          onSelfPractice: () => _openSelfPractice(context, ref, activeProblems),"
assert d.count(A3) == 1, d.count(A3)
d = d.replace(A3, N3)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK sections param")

# 3. chat_page_body 传参
p2 = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_body.dart"
d2 = open(p2, encoding="utf-8").read()
A4 = "            teaching: teaching,\n            reference: reference,\n            messages: messages,\n          ),"
N4 = (
    "            teaching: teaching,\n"
    "            reference: reference,\n"
    "            messages: messages,\n"
    "            activeProblems: activeProblems,\n"
    "          ),"
)
assert d2.count(A4) == 1, d2.count(A4)
d2 = d2.replace(A4, N4)
open(p2, "w", encoding="utf-8", newline="\n").write(d2)
print("OK body pass")
