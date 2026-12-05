# -*- coding: utf-8 -*-
import re, io, sys
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

layers = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_layers.dart', encoding='utf-8').read()
print('===== skill_layers.dart 引用 =====')
for m in re.finditer(r"'(genre-guide|reader-awareness)'", layers):
    print('@', m.start(), layers[max(0,m.start()-90):m.start()+90].replace(chr(10),' '))

for f in ['skill_registry.dart', 'skill_dispatcher.dart', 'syndrome_knowledge_base.dart',
          'technique_knowledge_base.dart']:
    path = r'D:\ai-teacher\yuesheng-flutter\lib\services' + '\\' + f
    try:
        d = open(path, encoding='utf-8').read()
    except FileNotFoundError:
        continue
    hits = list(re.finditer(r'genre-guide|reader-awareness', d))
    if hits:
        print('===== %s =====' % f)
        for m in hits:
            print('@', m.start(), d[max(0,m.start()-70):m.start()+70].replace(chr(10),' '))

# 测试引用
import glob
for f in glob.glob(r'D:\ai-teacher\yuesheng-flutter\test\**\*.dart', recursive=True):
    try:
        d = open(f, encoding='utf-8').read()
    except Exception:
        continue
    hits = list(re.finditer(r'genre-guide|reader-awareness', d))
    if hits:
        print('===== TEST %s =====' % f.split('yuesheng-flutter')[-1])
        for m in hits[:6]:
            print('@', m.start(), d[max(0,m.start()-60):m.start()+60].replace(chr(10),' '))
