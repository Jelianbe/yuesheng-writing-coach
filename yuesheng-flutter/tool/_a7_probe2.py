# -*- coding: utf-8 -*-
import io, sys, re, glob
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# skill 声明格式可能是 Skill(id: ...) 或别的
d = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart', encoding='utf-8').read()
for m in re.finditer(r'genre-guide', d):
    print('@', m.start(), '...', d[max(0,m.start()-120):m.start()+120].replace('\n',' '))
print()
# reader-awareness 声明格式
for m in re.finditer(r"'reader-awareness':", d):
    print('RA@', m.start(), d[m.start()-80:m.start()+100].replace('\n',' '))
print()
# _genreGuide 变量
i = d.find('_genreGuide')
print('_genreGuide @', i, d[i-200:i+100].replace('\n',' '))
