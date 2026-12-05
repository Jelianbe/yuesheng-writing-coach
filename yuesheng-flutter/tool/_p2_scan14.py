# -*- coding: utf-8 -*-
"""P2 侦察：kSyndromeIndexContent 定义 + 技法映射表位置 + P041 类型速查行。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"

# 索引内容定义
for f in sorted(glob.glob(base + r"\*.dart")):
    d = open(f, encoding="utf-8", errors="ignore").read()
    if "kSyndromeIndexContent" in d and "=" in d:
        print("INDEX in", os.path.basename(f))
        i = d.find("kSyndromeIndexContent")
        print(d[max(0, i - 200):i + 900])
        break

# manual_6 类型速查表 P041 行
d = open(base + r"\syndrome_kb_content_manual_6.dart", encoding="utf-8").read()
i = d.find("| motivation_deficit | P041")
print("\n=== P041 类型速查行 ===")
print(d[i - 200:i + 400])

# 技法映射行（手册里 `| P0XX 短名 | T 技法 |`）
j = d.find("| P041")
while j >= 0:
    line = d[j:d.find("\n", j)]
    if "T0" in line:
        print("\n=== P041 技法行 ===")
        print(line)
        break
    j = d.find("| P041", j + 1)
