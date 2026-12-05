# -*- coding: utf-8 -*-
"""P1-6：sections 补 imports。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\chat_page_sections.dart"
d = open(p, encoding="utf-8").read()

if "practice_launcher" not in d:
    a = "import 'message_list.dart';"
    assert d.count(a) == 1
    d = d.replace(a, a + "\nimport 'practice_launcher.dart';")

if "diagnosis_repository" not in d:
    a2 = "import '../providers/chat_store.dart';"
    assert d.count(a2) == 1
    d = d.replace(a2, a2 + "\nimport '../data/repositories/diagnosis_repository.dart';")

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK imports")
