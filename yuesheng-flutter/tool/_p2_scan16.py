# -*- coding: utf-8 -*-
"""P2 侦察：kSyndromeIndexContent / kSyndromeManualContent 生成处。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
for f in sorted(glob.glob(base + r"\*.dart")):
    d = open(f, encoding="utf-8", errors="ignore").read()
    if "kSyndromeIndexContent =" in d or "kSyndromeIndexContent =" in d or "kSyndromeManualContent =" in d:
        print("===", os.path.basename(f))
        for kw in ["kSyndromeIndexContent =", "kSyndromeManualContent ="]:
            i = d.find(kw)
            if i >= 0:
                print(d[max(0, i - 100):i + 1200])
