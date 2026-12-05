# -*- coding: utf-8 -*-
"""P2-9 侦察：message_injector 注入结构。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\message_injector.dart"
d = open(p, encoding="utf-8").read()
print("len", len(d))
for m in re.finditer(r"^\s{2}(Future<[^>]*> \w+\([^)]*\)|void \w+\([^)]*\)|String _\w+\([^)]*\))", d, re.M):
    print(m.group(0).strip()[:140])
print("===== 注入段关键词 =====")
for kw in ["markStage", "stage", "system", "inject"]:
    print(kw, d.count(kw))
