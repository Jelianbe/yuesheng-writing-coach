# -*- coding: utf-8 -*-
"""P2 侦察：P032-P041 名称。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\syndrome_registry.dart"
d = open(p, encoding="utf-8").read()
blocks = re.split(r"(?=SyndromeRecord\()", d)
for b in blocks:
    m = re.search(r"id: '(P0(3[2-9]|4[01]))'", b)
    if not m:
        continue
    name = re.search(r"name: '([^']+)'", b)
    kw = re.search(r"keyword: '([^']+)'", b)
    tl = re.search(r"typeLine: '([^']+)'", b)
    level = re.search(r"level: (SkillLevel\.\w+)", b)
    print(m.group(1), "|", (name.group(1) if name else "?"), "| kw:", (kw.group(1) if kw else "?"),
          "| type:", (tl.group(1) if tl else "?"), "|", (level.group(1) if level else "?"))
