# -*- coding: utf-8 -*-
"""P2-9 侦察：training_input_builder 全貌（_buildStateTransitionInput 调用处）。"""
import re

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\training_input_builder.dart"
d = open(p, encoding="utf-8").read()
print("len", len(d))
# 找 _buildStateTransitionInput 调用处
for m in re.finditer(r"_buildStateTransitionInput|_loadTrainingFields|StateTransitionInput\(", d):
    print(m.group(0), "at", m.start())
print("====== 文件结构 ======")
for m in re.finditer(r"^\s{2}(Future<[^>]*> \w+\([^)]*\)|StateTransitionInput _\w+\(|class \w+)", d, re.M):
    print(m.group(0).strip()[:130])
