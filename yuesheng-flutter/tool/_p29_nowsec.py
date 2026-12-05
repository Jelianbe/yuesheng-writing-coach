# -*- coding: utf-8 -*-
"""P2-9d：message_injector 补 nowSec import。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\message_injector.dart"
d = open(p, encoding="utf-8").read()
A = "import 'package:writingcoach/data/database/database.dart';"
N = (
    "import 'package:writingcoach/data/database/database.dart';\n"
    "import 'package:writingcoach/data/database/utils.dart' show nowSec;"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N, 1)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK nowSec import")
