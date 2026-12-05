# -*- coding: utf-8 -*-
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

P1 = r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p1.dart'
d = open(P1, encoding='utf-8').read()
print('P1 长度', len(d))
for m in re.finditer(r"const Skill (\w+) = Skill\([\s\S]*?id: '([^']+)'", d):
    print('SKILL:', m.group(2))
i = d.find('六、体裁识别与确认')
print('N35 新节 @', i, '| 矩阵引用残留:', d[i:i+700].count('容忍度矩阵'))
print('--- N35 新节开头 ---')
print(d[i:i+700])
