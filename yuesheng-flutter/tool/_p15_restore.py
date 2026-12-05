# -*- coding: utf-8 -*-
"""P1-5：补回被误删的 group 收尾 + main 收尾。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

a = "    });\n\n  group('P1-5 AbilityProgressChart'"
n = "    });\n  });\n}\n\n  group('P1-5 AbilityProgressChart'"
assert text.count(a) == 1, text.count(a)
text = text.replace(a, n)

# 现在结构：...#4 收尾\n  });   ← SyndromeHistoryList group 收尾\n}   ← main 收尾\n\n  group('P1-5 ...\n  });\n}\n\nString _dateStr
# P1-5 group 之后多了一个 main 收尾（原来的 334 行 }）→ 变成 main 外的孤立 }？检查 tail
tail = text[-60:]
print(repr(tail))
# 若 P1-5 group 后有 '\n}\n\nString _dateStr' 则该 } 为多余（main 已闭合）
a2 = "  });\n}\n\nString _dateStr(DateTime utc) {"
print("tail count a2:", text.count(a2))
open(p, "wb").write(text.encode("utf-8"))
print("OK restored")
