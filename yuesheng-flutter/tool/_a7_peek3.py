# -*- coding: utf-8 -*-
"""查 '37 条' 出现处。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\prompt_style_contract_test.dart', encoding='utf-8').read()
i = 0
while True:
    i = t.find('37 条', i)
    if i < 0:
        break
    print('@', i, t[max(0,i-120):i+80].replace('\n',' '))
    i += 1
