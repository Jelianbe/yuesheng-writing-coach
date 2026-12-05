# -*- coding: utf-8 -*-
"""P2 侦察：P041 训练段全文 + 手册索引表 + 技法映射行。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
d = open(base + r"\training_kb_content_4.dart", encoding="utf-8").read()
i = d.find("### P041")
print("=== P041 training ===")
print(d[i:i + 1600])

# 索引表
d2 = open(base + r"\syndrome_kb_content_manual_6.dart", encoding="utf-8").read()
j = d2.find("## 症候索引表")
if j < 0:
    j = d2.find("| P003 |")
print("=== index table ===")
print(d2[j:j + 800])
