# -*- coding: utf-8 -*-
"""P2-8 侦察：_LoadedContext 构建函数 + getAttachedFilesByIds 签名。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\services\chat_service.dart", encoding="utf-8").read()
# 找构建 _LoadedContext 的函数（_sendMessageCore 内步骤）
i = d.find("// 4. 加载活跃症候")
print("=== _LoadedContext 构建上下文 ===")
print(d[max(0, i - 2400):i + 200])

# ReferenceCapability 签名
d2 = open(base + r"\contracts\reference_capability.dart", encoding="utf-8").read()
print("\n=== getAttachedFilesByIds 签名 ===")
j = d2.find("getAttachedFilesByIds")
print(d2[j - 200:j + 300])
