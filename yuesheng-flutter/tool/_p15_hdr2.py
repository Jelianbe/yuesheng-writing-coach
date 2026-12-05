# -*- coding: utf-8 -*-
"""P1-5：补回 _dateStr 函数头（精确）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

tail = text[-120:]
print(repr(tail))
idx = text.find("  return '${utc.year.toString().padLeft(4, '0')}-'")
print("idx:", idx)
if idx < 0:
    print("FAIL not found"); sys.exit(1)
# 找到前面最近的 '}\n' 边界（main 的收尾）
before = text[:idx]
j = before.rfind("}\n")
print(repr(before[j-20:j+30]))
# 构造：把 '}\n\n\n  return' 替换为 '}\n\nString _dateStr(DateTime utc) {\n  return'
seg = "  return '${utc.year.toString().padLeft(4, '0')}-'"
a = "}\n\n\n" + seg
n = "}\n\nString _dateStr(DateTime utc) {\n" + seg
assert text.count(a) == 1, text.count(a)
text = text.replace(a, n)
open(p, "wb").write(text.encode("utf-8"))
print("OK header")
