# -*- coding: utf-8 -*-
"""P2 侦察：EvaluationSummaryInput 类 + StateTransitionInput 构造调用（fsrsIntervalDays: 0）。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"
d = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
j = d.find("StateTransitionInput buildStateTransitionInput")
if j < 0:
    j = d.find("StateTransitionInput(")
print("=== StateTransitionInput 构造 ===")
print(d[max(0, j - 400):j + 900])
