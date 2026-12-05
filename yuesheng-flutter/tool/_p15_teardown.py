# -*- coding: utf-8 -*-
"""P1-5：addTearDown 包 lambda。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")
a = "      addTearDown(tester.view.reset);\n"
n = "      addTearDown(() => tester.view.reset());\n"
c = text.count(a)
assert c == 2, c
text = text.replace(a, n)
open(p, "wb").write(text.encode("utf-8"))
print("OK teardown x2")
