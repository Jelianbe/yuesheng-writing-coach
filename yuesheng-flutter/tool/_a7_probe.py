# -*- coding: utf-8 -*-
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

d = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart', encoding='utf-8').read()
i = d.find("id: 'genre-guide'")
print('genre-guide 声明 @', i)
print(d[i-300:i+300])
# 到下一个 Skill 声明
nxt = d.find("id: '", i+30)
print('到下一个声明距离', nxt-i)
print('=== 内容预览 ===')
print(d[i:nxt][:1200])
print('=== N35 在 genre-guide 内? ===')
seg = d[i:nxt]
for kw in ['N35', '裁决', 'genre', '体裁']:
    for m in re.finditer(kw, seg):
        print(kw, '@', m.start())
        break
