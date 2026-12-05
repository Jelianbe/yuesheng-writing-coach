# -*- coding: utf-8 -*-
"""P2 侦察：training_input_builder 公开函数 + teaching_state 行模型。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
print("=== 函数签名 ===")
for m in re.finditer(r"^(TransitionInput|StateTransitionInput|TrainingPerformance|EvaluationInput|[\w<>?]+)\s+(\w+)\s*\(", d, re.M):
    print(" ", m.group(1), m.group(2))
print("len", len(d))

d3 = open(base + r"\data\repositories\teaching_state_repository.dart", encoding="utf-8").read()
print("\n=== TeachingStateRow ===")
i3 = d3.find("TeachingStateRow")
print(d3[max(0, i3 - 100):i3 + 800])
