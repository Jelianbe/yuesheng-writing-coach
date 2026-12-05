# -*- coding: utf-8 -*-
"""括号配对检查。"""
p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, encoding="utf-8").read()
i = d.find("group('P1-5")
seg = d[i:]
for ch in "(){}[]":
    print(ch, seg.count(ch))
