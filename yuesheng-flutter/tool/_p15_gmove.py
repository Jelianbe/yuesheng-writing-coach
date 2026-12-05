# -*- coding: utf-8 -*-
"""P1-5：把 group 移入 main（删 main 提前的收尾 }）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

# 文件已是 LF。结构：...  });\n}\n\n  group('P1-5 AbilityProgressChart' ...  });\n}\n\nString _dateStr
a = "    });\n  });\n}\n\n  group('P1-5 AbilityProgressChart'"
n = "    });\n\n  group('P1-5 AbilityProgressChart'"
assert text.count(a) == 1, text.count(a)
text = text.replace(a, n)

# 验证 main 只收尾一次：最后一个 '}\n\nString _dateStr' 保留
open(p, "wb").write(text.encode("utf-8"))
print("OK group moved in")
