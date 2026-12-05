# -*- coding: utf-8 -*-
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# 1) genre-guide 体积与 N35 段
d = open(r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p1.dart', encoding='utf-8').read()
i = d.find('const Skill _genreGuide')
j = d.find('const Skill ', i+20)
seg = d[i:j]
print('genre-guide 声明区字符数:', len(seg))
n35 = seg.find('体裁未确认')
if n35 >= 0:
    print('N35 段起点 @', n35, '（声明区内相对）')
    print('N35 段首行:', seg[n35-60:n35+120].replace('\n', ' '))

# 2) reader-awareness §五
ra_path = None
for f in [r'D:\ai-teacher\yuesheng-flutter\lib\services\skills_diagnosis_p1.dart',
          r'D:\ai-teacher\yuesheng-flutter\lib\services\skill_registry.dart']:
    t = open(f, encoding='utf-8').read()
    if 'reader-awareness' in t and '§五' in t or '五、' in t and '_readerAwareness' in t:
        ra_path = f
print('RA 文件?', ra_path)

# 找 _readerAwareness 定义
import glob
for f in glob.glob(r'D:\ai-teacher\yuesheng-flutter\lib\**\*.dart', recursive=True):
    try:
        t = open(f, encoding='utf-8').read()
    except Exception:
        continue
    if re.search(r'const Skill _readerAwareness\s*=', t):
        k = t.find('const Skill _readerAwareness')
        l = t.find('const Skill ', k+20)
        seg2 = t[k:l]
        print('RA 定义在', f, '长度', len(seg2))
        # §五 位置
        m = re.search(r'## 五、|### 五、|§五', seg2)
        print('§五 位置:', m.start() if m else None, '内容:', seg2[m.start():m.start()+300].replace('\n',' ') if m else '')
        break

# 3) kDiagnosisP1 引用
t = open(r'D:\ai-teacher\yuesheng-flutter\test\services\diagnosis_output_semantics_test.dart', encoding='utf-8').read()
for m in re.finditer(r'kDiagnosisP1', t):
    print('kDiagnosisP1 @', m.start(), t[m.start()-80:m.start()+80].replace('\n', ' '))
