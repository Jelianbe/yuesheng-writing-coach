# -*- coding: utf-8 -*-
"""skill_registry skill 清单。"""
import re

d = open(r"D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart", encoding="utf-8").read()
print("lines:", len(d.split("\n")))
ids = re.findall(r"id: '([^']+)'", d)
print("skill ids:", len(ids))
for s in ids:
    print("  ", s)
