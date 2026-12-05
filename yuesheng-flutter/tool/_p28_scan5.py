# -*- coding: utf-8 -*-
"""P2-8：send_message_test 的 ChatService 构造方式。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\services\chat_service_send_message_test.dart"
d = open(p, encoding="utf-8").read()
i = d.find("ChatService(")
print(d[max(0, i - 2500):i + 200])
