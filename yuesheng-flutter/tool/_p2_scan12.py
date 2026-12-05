# -*- coding: utf-8 -*-
"""P2 侦察：A 动作清单 + 索引表/类型速查/技法映射位置 + training_kb_content_4 结构。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"

# A 动作清单
for f in sorted(glob.glob(base + r"\coaching_actions*.dart")) + sorted(glob.glob(base + r"\*action*.dart")):
    d = open(f, encoding="utf-8", errors="ignore").read()
    for m in re.finditer(r"'(A\d{3})'\s*:\s*'([^']+)'", d):
        print(os.path.basename(f), m.group(1), m.group(2)[:30])
    for m in re.finditer(r"A\d{3}", d):
        pass
print("---")

# manual_6 中 P041 段后的表格
d = open(base + r"\syndrome_kb_content_manual_6.dart", encoding="utf-8").read()
for kw in ["症候类型速查", "技法映射", "索引表"]:
    j = d.find(kw)
    print(kw, "at", j)
    if j >= 0:
        print(d[j:j + 400])
        print("...")
