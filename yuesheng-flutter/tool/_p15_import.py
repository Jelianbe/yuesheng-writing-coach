# -*- coding: utf-8 -*-
"""P1-5：补 display_types import（CRLF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\types\display_types.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

if "import '../services/growth_service.dart';" in text:
    print("already"); sys.exit(0)

anchors = [
    "import 'teaching_types.dart';\r\n",
    "import 'teaching_types.dart';\n",
]
for a in anchors:
    if text.count(a) == 1:
        text = text.replace(a, a + "import '../services/growth_service.dart';\r\n")
        open(p, "wb").write(text.encode("utf-8"))
        print("OK import")
        sys.exit(0)
print("FAIL anchor"); sys.exit(1)
