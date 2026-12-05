# -*- coding: utf-8 -*-
"""P2 侦察：_buildStateTransitionInput 完整实现 + EvaluationSummaryInput 结构。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"
d = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
i = d.find("_buildStateTransitionInput")
print("=== _buildStateTransitionInput ===")
print(d[i - 100:i + 1600])

print("\n=== EvaluationSummaryInput ===")
j = d.find("class EvaluationSummaryInput")
print(d[j:j + 1200])
