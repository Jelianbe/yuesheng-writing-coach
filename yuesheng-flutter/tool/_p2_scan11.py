# -*- coding: utf-8 -*-
"""P2 侦察：技法库全部技法清单 + 风格相关。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
for f in sorted(glob.glob(base + r"\technique_kb_content*.dart")):
    d = open(f, encoding="utf-8").read()
    for m in re.finditer(r"^### (T\d{3}) ([^\n]+)", d, re.M):
        print(m.group(1), m.group(2)[:40])
