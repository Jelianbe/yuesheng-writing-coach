# -*- coding: utf-8 -*-
"""诊断 old_test 不匹配原因。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# 从 _a7_tests.py 提取 old_test
src = open(r'D:\ai-teacher\yuesheng-flutter\tool\_a7_tests.py', encoding='utf-8').read()
i = src.find('old_test = """')
j = src.find('"""', i + 14)
old_test = src[i+14:j]
print('old_test 长度', len(old_test))

t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
print('t 含 old_test?', old_test in t)

# 逐行对比前 5 行
seg = t[t.find("test('N35 段落落在 _genreGuide"):]
seg = seg[:seg.find('    });')+6]
ot_lines = old_test.split('\n')
seg_lines = seg.split('\n')
for k in range(min(6, len(ot_lines), len(seg_lines))):
    a, b = ot_lines[k], seg_lines[k]
    print(k, '| OT:', repr(a[:80]))
    print(k, '| SE:', repr(b[:80]))
    print(k, '| EQ:', a == b)
