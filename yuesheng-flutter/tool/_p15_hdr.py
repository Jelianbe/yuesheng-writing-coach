# -*- coding: utf-8 -*-
"""P1-5：补回 _dateStr 函数头。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

for a, n in [
    ("}\n\n\n  return '${utc.year", "}\n\nString _dateStr(DateTime utc) {\n  return '${utc.year"),
    ("}\n\n  return '${utc.year", "}\n\nString _dateStr(DateTime utc) {\n  return '${utc.year"),
]:
    if text.count(a) == 1:
        text = text.replace(a, n)
        print("OK", a[:20]); break
else:
    print("FAIL header"); sys.exit(1)

open(p, "wb").write(text.encode("utf-8"))
