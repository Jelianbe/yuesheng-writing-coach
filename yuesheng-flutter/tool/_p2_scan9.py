# -*- coding: utf-8 -*-
"""P2 侦察：测试 #3 训练库断言实现。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\test\services\four_libraries_consistency_test.dart"
d = open(p, encoding="utf-8").read()
i = d.find("test('#3")
print(d[i:i + 1200])
