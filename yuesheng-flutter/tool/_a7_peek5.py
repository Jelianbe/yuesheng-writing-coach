# -*- coding: utf-8 -*-
"""sem 残留 genre-guide 位置。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
i = 0
while True:
    i = t.find('genre-guide', i)
    if i < 0:
        break
    print('@', i, t[max(0,i-100):i+100].replace('\n',' '))
    i += 1
