# -*- coding: utf-8 -*-
"""P1-6：sections ChatWelcome 传 onSelfPractice。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
d = open(p, encoding="utf-8").read()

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
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK onSelfPractice wired")
