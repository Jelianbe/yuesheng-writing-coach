# -*- coding: utf-8 -*-
"""P2 侦察：类型速查表 + 技法映射表实际行。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
d = open(base + r"\syndrome_kb_content_manual_6.dart", encoding="utf-8").read()
i = d.find("症候类型速查")
print("=== 类型速查表全文 ===")
print(d[i:i + 1500])
