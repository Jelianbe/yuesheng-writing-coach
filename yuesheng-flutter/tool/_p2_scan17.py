# -*- coding: utf-8 -*-
"""P2 侦察：kSyndromeManualContent 拼接结构。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\syndrome_kb_content.dart"
d = open(p, encoding="utf-8").read()
i = d.find("final String kSyndromeManualContent =")
print(d[i:i + 2500])
