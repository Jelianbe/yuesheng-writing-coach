# -*- coding: utf-8 -*-
"""P2-8：send_message_test 的 referenceRepo / ChatService 注入。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\services\chat_service_send_message_test.dart"
d = open(p, encoding="utf-8").read()
for kw in ["referenceRepo", "ReferenceCapability", "ChatService("]:
    i = d.find(kw)
    print("=====", kw, "at", i)
    if i >= 0:
        print(d[max(0, i - 500):i + 400])
        break
