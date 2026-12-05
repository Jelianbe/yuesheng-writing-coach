# -*- coding: utf-8 -*-
"""P2 侦察：training_knowledge_base 组织 + P041 训练段来源。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"
d = open(base + r"\training_knowledge_base.dart", encoding="utf-8").read()
print("=== training_knowledge_base 前 3000 ===")
print(d[:3000])
