# -*- coding: utf-8 -*-
"""P1-5：test → testWidgets。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

a = "  group('P1-5 AbilityProgressChart', () {\n    test('#C1"
n = "  group('P1-5 AbilityProgressChart', () {\n    testWidgets('#C1"
assert text.count(a) == 1
text = text.replace(a, n)

a2 = "    test('#C2"
n2 = "    testWidgets('#C2"
assert text.count(a2) == 1
text = text.replace(a2, n2)

open(p, "wb").write(text.encode("utf-8"))
print("OK testWidgets")
