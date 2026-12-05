# -*- coding: utf-8 -*-
"""看 prompt_style_contract_test 的结构：expected 表如何被使用。"""
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\prompt_style_contract_test.dart', encoding='utf-8').read()
# 主结构
for m in re.finditer(r'(test|group)\(', t):
    print(m.start(), t[m.start():m.start()+80].replace('\n',' '))
print('=== 前 60 行 ===')
print('\n'.join(t.split('\n')[:60]))
