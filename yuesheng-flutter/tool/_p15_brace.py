# -*- coding: utf-8 -*-
"""P1-5：定位段内所有 { 与 }。"""
p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, encoding="utf-8").read()
i = d.find("group('P1-5")
seg = d[i:]
for idx, ch in enumerate(seg):
    if ch in "{}":
        line = seg[:idx].count("\n") + 1
        print(line, ch, repr(seg[max(0, idx - 30):idx + 40]))
