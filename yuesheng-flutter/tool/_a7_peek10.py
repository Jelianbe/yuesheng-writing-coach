# -*- coding: utf-8 -*-
"""事实核查。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
i = t.find("test('N35 段落落在 _genreGuide")
j = t.find("    });", i) + 8
print('=== sem @%d 块 ===' % i)
print(t[i:j][:600])
print('=== 全文含 new_test 标记? ===')
print('A7 迁移后宿主 出现:', t.count('A7 迁移后宿主'))
print('genre-guide 出现总次数:', t.count('genre-guide'))

src = open(r'D:\ai-teacher\yuesheng-flutter\tool\_a7_tests.py', encoding='utf-8').read()
i2 = src.find('old_test = """')
j2 = src.find('"""', i2 + 14)
old_test = src[i2+14:j2]
print('=== _a7_tests.py old_test 长度', len(old_test), '===' )
print('t 含 old_test?', old_test in t)
