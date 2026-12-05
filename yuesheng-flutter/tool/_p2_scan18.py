# -*- coding: utf-8 -*-
"""P2 侦察：P041 训练段结构（training_kb_content_4 尾部）。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\training_kb_content_4.dart"
d = open(p, encoding="utf-8").read()
i = d.find("## P041")
print("=== P041 training ===")
print(d[i:i + 2200])
