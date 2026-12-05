# -*- coding: utf-8 -*-
"""P1-6：ChatMessageSection 字段 + 构造参数（重写）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
d = open(p, encoding="utf-8").read()

A = "  final ChatReferenceController reference;\n  final ChatMessagesController messages;\n\n  const ChatMessageSection({"
N = (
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

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK fields")

# body 传参
p2 = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_body.dart"
d2 = open(p2, encoding="utf-8").read()
A3 = "            reference: reference,\n            messages: messages,\n          ),"
N3 = (
    "            reference: reference,\n"
    "            messages: messages,\n"
    "            activeProblems: activeProblems,\n"
    "          ),"
)
assert d2.count(A3) == 1, d2.count(A3)
d2 = d2.replace(A3, N3)
open(p2, "w", encoding="utf-8", newline="\n").write(d2)
print("OK body")
