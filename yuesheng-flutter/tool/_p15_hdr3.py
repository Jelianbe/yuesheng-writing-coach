# -*- coding: utf-8 -*-
"""P1-5：统一行尾为 LF 并重建文件尾（group 入 main + 函数头）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8").replace("\r\n", "\n")

# 定位坏尾：main 收尾 '  });\n}\n' 之后是 group 残留？先打印关键区
i = text.find("  group('P1-5 AbilityProgressChart'")
j = text.find("String _dateStr(DateTime utc) {")
print("group idx:", i, "hdr idx:", j)
print(repr(text[-160:]))

# 当前结构（预期）：...group...\n  });\n}\n\n\n  return '${utc.year...};\n}\n
# 修复：找到 '  return '${utc.year' 前最近的 '}\n'，把 '}\n\n\n  return' → '}\n\nString _dateStr(DateTime utc) {\n  return'
seg = "  return '${utc.year.toString().padLeft(4, '0')}-'"
a = "}\n\n\n" + seg
n = "}\n\nString _dateStr(DateTime utc) {\n" + seg
if text.count(a) != 1:
    print("variant A count:", text.count(a))
    a2 = "}\n\n" + seg
    n2 = "}\n\nString _dateStr(DateTime utc) {\n" + seg
    if text.count(a2) == 1:
        text = text.replace(a2, n2)
    else:
        print("FAIL header variants"); sys.exit(1)
else:
    text = text.replace(a, n)

open(p, "wb").write(text.encode("utf-8"))
print("OK LF + header")
