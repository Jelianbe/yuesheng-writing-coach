# -*- coding: utf-8 -*-
"""训练 skill 清单（skills_training 系 + 全库 id）。"""
import re, os

root = r"D:\ai-teacher\yuesheng-flutter\lib\services"
ids = []
for f in os.listdir(root):
    if not f.endswith(".dart"): continue
    d = open(os.path.join(root, f), encoding="utf-8").read()
    for m in re.finditer(r"id: '([^']+)'", d):
        ids.append((f, m.group(1)))
print("total:", len(ids))
for f, s in ids:
    print("  ", f, "->", s)
