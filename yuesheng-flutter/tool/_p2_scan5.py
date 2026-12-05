# -*- coding: utf-8 -*-
"""P2 侦察：找 P041 手册段/训练段/索引表真实位置。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
for f in sorted(glob.glob(base + r"\syndrome_kb_content_manual_*.dart")):
    d = open(f, encoding="utf-8").read()
    if "P041" in d:
        i = d.find("### P041")
        print(os.path.basename(f), "manual P041 at", i)
for f in sorted(glob.glob(base + r"\training_kb_content_*.dart")):
    d = open(f, encoding="utf-8").read()
    if "P041" in d:
        i = d.find("### P041")
        print(os.path.basename(f), "training P041 at", i)
# 索引表位置
for f in sorted(glob.glob(base + r"\syndrome_kb_content_manual_*.dart")):
    d = open(f, encoding="utf-8").read()
    for kw in ["索引表", "症候索引"]:
        j = d.find(kw)
        if j >= 0:
            print(os.path.basename(f), kw, "at", j)
