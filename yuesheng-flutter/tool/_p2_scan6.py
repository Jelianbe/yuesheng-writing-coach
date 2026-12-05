# -*- coding: utf-8 -*-
"""P2 侦察：manual_6 尾部结构 + P041 训练段位置。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
d = open(base + r"\syndrome_kb_content_manual_6.dart", encoding="utf-8").read()
print("=== manual_6 尾部 2000 ===")
print(d[-2000:])

print("\n=== P041 在训练库 ===")
for f in sorted(glob.glob(base + r"\training_kb_content_*.dart")):
    dd = open(f, encoding="utf-8").read()
    if "P041" in dd:
        for m in re.finditer("P041", dd):
            print(os.path.basename(f), m.start(), dd[max(0, m.start() - 80):m.start() + 120].replace("\n", " ")[:190])
