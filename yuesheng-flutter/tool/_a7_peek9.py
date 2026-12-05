# -*- coding: utf-8 -*-
"""sem 残留旧宿主引用定位。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
for kw in ['_genreGuide', "id: 'genre-guide'"]:
    i = 0
    while True:
        i = t.find(kw, i)
        if i < 0:
            break
        print(kw, '@', i, t[max(0,i-90):i+90].replace('\n',' '))
        i += 1
