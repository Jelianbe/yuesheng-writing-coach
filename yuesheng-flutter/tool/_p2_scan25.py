# -*- coding: utf-8 -*-
"""P2 侦察：chat_service 依赖注入 + reference repo 引用 API。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"
d = open(base + r"\services\chat_service.dart", encoding="utf-8").read()
print("=== ChatService 构造 ===")
i = d.find("class ChatService")
j = d.find("class ChatService {")
print(d[j:j + 2200])
