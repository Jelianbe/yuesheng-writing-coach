# -*- coding: utf-8 -*-
"""提取 N35 锚点测试原文。"""
import io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
i = t.find("test('N35 段落落在 _genreGuide")
j = t.find('    });', i) + len('    });')
print(repr(t[i:j]))
