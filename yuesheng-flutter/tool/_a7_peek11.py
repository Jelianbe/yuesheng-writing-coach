# -*- coding: utf-8 -*-
"""查 prompt_style 分布自检期望值。"""
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\prompt_style_contract_test.dart', encoding='utf-8').read()
i = t.find('三档分布与期望一致')
print(t[i:i+800])
