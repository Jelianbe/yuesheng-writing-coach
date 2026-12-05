# -*- coding: utf-8 -*-
"""查看 prompt_style_contract_test 的 genre-guide 条目。"""
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\prompt_style_contract_test.dart', encoding='utf-8').read()
for m in re.finditer(r"'genre-guide'", t):
    print('@', m.start())
    print(t[max(0, m.start()-250):m.start()+120])
    print('---')
