# -*- coding: utf-8 -*-
"""P1-5：删 group 前的多余 main 收尾（保留 SyndromeHistoryList 收尾）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

a = "    });\n  });\n}\n\n  group('P1-5 AbilityProgressChart'"
n = "    });\n  });\n\n  group('P1-5 AbilityProgressChart'"
assert text.count(a) == 1, text.count(a)
text = text.replace(a, n)
open(p, "wb").write(text.encode("utf-8"))
print("OK dedup")
