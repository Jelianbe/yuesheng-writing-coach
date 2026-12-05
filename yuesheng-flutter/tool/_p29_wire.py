# -*- coding: utf-8 -*-
"""P2-9：training_input_builder 接入 fsrsIntervalDays。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\training_input_builder.dart"
d = open(p, encoding="utf-8").read()

# 1. import
A0 = "import 'package:writingcoach/services/training_evaluator.dart';"
N0 = "import 'package:writingcoach/services/spaced_repetition.dart';\nimport 'package:writingcoach/services/training_evaluator.dart';"
if A0 not in d:
    # 找已有 import 行插入
    raise SystemExit("import anchor not found")
d = d.replace(A0, N0, 1)

# 2. fsrsIntervalDays 硬编码 0 → 计算值
A1 = "    fsrsIntervalDays: 0, // FSRS 未启用；consolidating → mastered 走代理/毕业复核路径"
N1 = "    // P2-9：FSRS 间隔（指数增长封顶 14，与 training_evaluator fsrsReady 判据对齐）\n"
N1 += "    fsrsIntervalDays: fsrsIntervalDaysFor(consecutivePasses),"
assert d.count(A1) == 1, d.count(A1)
d = d.replace(A1, N1)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK fsrs wired")
