# -*- coding: utf-8 -*-
"""P2 侦察：A009/A016 适用表位置。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
for f in sorted(glob.glob(base + r"\*.dart")):
    d = open(f, encoding="utf-8", errors="ignore").read()
    if "A009" not in d or "**适用**" not in d:
        continue
    print("=====", os.path.basename(f))
    for m in re.finditer(r"### A009[\s\S]{0,900}?|### A016[\s\S]{0,900}?", d):
        seg = m.group(0)
        if "**适用**" in seg:
            i = seg.find("**适用**")
            print(" ", seg[:40].replace("\n", " "), "|", seg[i:i + 160].replace("\n", " "))
