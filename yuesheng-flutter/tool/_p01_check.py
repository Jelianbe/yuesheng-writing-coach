# -*- coding: utf-8 -*-
"""检查实验文本是否命中诊断信号词（强 + 弱）。"""
import os, sys

strong = ['诊断', '评价', '点评', '看看这段', '帮我分析', '分析一下', '提提意见', '看看有什么问题',
          'diagnose', 'diagnosis', 'analyze', 'analysis', 'review', 'improve', 'feedback', 'comment']
weak = ['怎么改', '哪里不好', '怎么改进']

d = os.path.join(os.path.dirname(os.path.abspath(__file__)), "_p01_msg")
ok = True
for f in sorted(os.listdir(d)):
    if not f.endswith(".txt"):
        continue
    t = open(os.path.join(d, f), encoding="utf-8").read().strip()
    hits = [w for w in strong + weak if w in t]
    flag = "OK " if not hits else "HIT"
    if hits:
        ok = False
    print(f"{f}: {flag} {hits}")
print("ALL SAFE" if ok else "HAS HITS")
