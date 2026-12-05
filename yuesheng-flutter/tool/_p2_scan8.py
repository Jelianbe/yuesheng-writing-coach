# -*- coding: utf-8 -*-
"""P2 侦察：四库一致性测试中训练/技法相关断言。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\services\four_libraries_consistency_test.dart"
d = open(p, encoding="utf-8").read()
print("len", len(d))
# 打印所有 test 标题
for m in re.finditer(r"test\('#?(\d+) ([^']+)'", d):
    print(m.group(1), m.group(2))
