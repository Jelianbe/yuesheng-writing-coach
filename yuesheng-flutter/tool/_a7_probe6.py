# -*- coding: utf-8 -*-
import io, sys, re, glob
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

d = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p1.dart', encoding='utf-8').read()
print('文件总长', len(d))
# 全部 Skill 声明
for m in re.finditer(r"const Skill (\w+) = Skill\(\s*\n\s*meta: SkillMeta\(\s*\n\s*id: '([^']+)'", d):
    print('SKILL:', m.group(2), '@', m.start())
# 找 §3.9
for m in re.finditer(r'3\.9', d):
    print('3.9 @', m.start(), d[m.start()-60:m.start()+100].replace('\n',' '))
# N35 全文
i = d.find('体裁未确认')
j = d.find("''',\n);", i)
seg = d[i:j]
print('N35 段字符数', len(seg))
print('N35 段全文:')
print(seg)
