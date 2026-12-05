# -*- coding: utf-8 -*-
"""P2-8 侦察：上下文加载步骤函数 + getAttachedFilesByIds 签名。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\services\chat_service.dart", encoding="utf-8").read()
i = d.find("// 4. 加载活跃症候")
print("=== 上下文加载函数 ===")
# 向上找函数签名
j = d.rfind("Future<", 0, i)
print(d[j:i + 400])

d2 = open(base + r"\contracts\reference_capability.dart", encoding="utf-8").read()
print("\n=== getAttachedFilesByIds ===")
k = d2.find("getAttachedFilesByIds")
print(d2[k - 300:k + 200])
