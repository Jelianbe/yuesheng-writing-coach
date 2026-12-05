# -*- coding: utf-8 -*-
"""P2-7：coaching-actions-v2 A009/A016 适用列表加「声线漂移」。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\skills_training_p4.dart"
d = open(p, encoding="utf-8").read()

A1 = "**适用**：节奏停滞、句式单一、高潮疲软、过渡生硬、跳跃叙事/过度概括、章节钩子缺失、段落失控、节奏比例失衡、金手指失衡、升级节奏失衡、对话注水、流水账叙述"
N1 = A1 + "、声线漂移"
assert d.count(A1) == 1, d.count(A1)
d = d.replace(A1, N1)

A2 = "**适用**：重复用词/基础语病、语言堆砌"
N2 = "**适用**：重复用词/基础语病、语言堆砌、声线漂移"
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK actions P042")
