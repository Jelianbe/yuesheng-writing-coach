# -*- coding: utf-8 -*-
"""P2 侦察：session/teaching_state 的 beginnerLevel API + training_input_builder 调用方。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\data\repositories\teaching_state_repository.dart", encoding="utf-8").read()
print("=== teaching_state_repository API ===")
for m in re.finditer(r"(Future<[^>]+>|Future<void>|String\?|int|bool)\s+(\w+)\s*\(", d):
    print(" ", m.group(1), m.group(2))
for m in re.finditer(r"beginnerLevel|BeginnerLevel", d):
    print("  hit:", d[max(0, m.start() - 60):m.start() + 80].replace("\n", " "))

print("\n=== training_input_builder 顶层 ===")
d2 = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
i = d2.find("buildTransitionInput")
if i < 0:
    i = d2.find("TransitionInput build")
print(d2[max(0, i - 300):i + 800])
