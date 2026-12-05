# -*- coding: utf-8 -*-
"""P2-8：outline 既有测试内容。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\skill_registry_l2_test.dart"
d = open(p, encoding="utf-8").read()
i = d.find("isOutlineContext")
print(d[max(0, i - 800):i + 600])
