# -*- coding: utf-8 -*-
"""P2-9 侦察：fsrsIntervalDays 硬编码 + fsrsReady + P3 承诺段落。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
print("=== fsrsIntervalDays 出现 ===")
for m in re.finditer("fsrsIntervalDays", d):
    print(d[max(0, m.start() - 300):m.start() + 120].replace("\n", " "))
    print("---")

d2 = open(base + r"\services\training_evaluator.dart", encoding="utf-8").read()
print("\n=== fsrsReady 判据 ===")
i = d2.find("fsrsReady")
print(d2[max(0, i - 400):i + 200])

d3 = open(base + r"\services\skills_advanced_outline_p4.dart", encoding="utf-8").read()
print("\n=== P3 症候复习调度承诺 ===")
i = d3.find("复习调度")
print(d3[max(0, i - 400):i + 400])
