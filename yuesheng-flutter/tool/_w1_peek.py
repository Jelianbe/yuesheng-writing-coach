# -*- coding: utf-8 -*-
"""manuscript_detail Tab 标题核查。"""
import io, sys, re
sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding='utf-8', errors='replace')
d = open(r'D:\ai-teacher\yuesheng-flutter\lib\widgets\manuscript_detail_page.dart', encoding='utf-8').read()
for kw in ['章节', '文件', '对话', '成长', '世界观', '资料', '设定']:
    for m in re.finditer(kw, d):
        ctx = d[max(0, m.start()-50):m.start()+40].replace('\n', ' ')
        print(kw, '@', m.start(), '|', ctx)
