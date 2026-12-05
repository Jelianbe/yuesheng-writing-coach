# -*- coding: utf-8 -*-
"""查 l2_test 中 genre-guide 两处上下文精确文本。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\skill_registry_l2_test.dart', encoding='utf-8').read()
i = 0
while True:
    i = t.find('genre-guide', i)
    if i < 0:
        break
    print('@', i)
    print(repr(t[max(0,i-260):i+60]))
    print()
    i += 1
