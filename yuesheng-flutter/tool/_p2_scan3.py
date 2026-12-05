# -*- coding: utf-8 -*-
"""P2 侦察：P041 完整 SyndromeRecord + 索引表/训练段位置。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\syndrome_registry.dart"
d = open(p, encoding="utf-8").read()
i = d.find("id: 'P041'")
print("=== P041 record ===")
print(d[max(0, i - 400): i + 2100])

# 索引表文件
for f in ["syndrome_kb_content_manual_1.dart", "syndrome_kb_content_manual_6.dart"]:
    d2 = open(r"D:\ai-teacher\yuesheng-flutter\lib\services" + "\\" + f, encoding="utf-8").read()
    if "## 症候索引表" in d2 or "## 索引表" in d2:
        print("=== index in", f)
        j = d2.find("| P003 |")
        print(d2[j:j + 700])

# P041 训练段
for f in ["training_kb_content_1.dart", "training_kb_content_2.dart", "training_kb_content_3.dart", "training_kb_content_4.dart"]:
    d3 = open(r"D:\ai-teacher\yuesheng-flutter\lib\services" + "\\" + f, encoding="utf-8").read()
    if "P041" in d3:
        j = d3.find("### P041")
        print("=== training in", f, "===")
        print(d3[j:j + 900])
        break
