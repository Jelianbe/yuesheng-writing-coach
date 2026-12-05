# -*- coding: utf-8 -*-
"""P2-8：send_message 测试结构侦察。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\services\chat_service_send_message_test.dart"
d = open(p, encoding="utf-8").read()
print("len", len(d))
for m in re.finditer(r"(group|test)\('([^']*)'", d):
    print(m.group(1), ":", m.group(2)[:60])
