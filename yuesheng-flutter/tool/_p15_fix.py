# -*- coding: utf-8 -*-
"""P1-5：把 group 移回 main 内。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

start = text.find("  group('P1-5 AbilityProgressChart'")
end = text.find("String _dateStr(DateTime utc) {")
assert start > 0 and end > start, (start, end)
block = text[start:end]
text = text[:start] + text[end:]

anchor = "  });\n}\n\nString _dateStr"
assert text.count(anchor) == 1
text = text.replace(anchor, "  });\n" + block + "\n}\n\nString _dateStr")

open(p, "wb").write(text.encode("utf-8"))
print("OK moved")
