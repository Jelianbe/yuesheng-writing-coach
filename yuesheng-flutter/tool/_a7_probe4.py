# -*- coding: utf-8 -*-
import io, sys, re, glob
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# _genreGuide 从哪个文件 import 而来？看 skill_registry.dart 头部 import
d = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart', encoding='utf-8').read()
for line in d.split('\n')[:80]:
    if 'import' in line:
        print(line)
