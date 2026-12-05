# -*- coding: utf-8 -*-
import io, sys, re, glob
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')

# 找 _genreGuide 定义
for f in glob.glob(r'D:\ai-teacher\yuesheng-flutter\lib\**\*.dart', recursive=True):
    try:
        d = open(f, encoding='utf-8').read()
    except Exception:
        continue
    if '_genreGuide' in d and '=' in d:
        m = re.search(r'final String _genreGuide\s*=', d)
        if m:
            print('DEF', f)
        # Skill(  id: 'genre-guide'
        for m in re.finditer(r"Skill\(\s*\n?\s*id:\s*'genre-guide'", d):
            print('SKILL-DECL', f, '@', m.start())
        # 注册表 map
        for m in re.finditer(r"'genre-guide':\s*\w+", d):
            print('MAP', f, '@', m.start(), m.group(0))
