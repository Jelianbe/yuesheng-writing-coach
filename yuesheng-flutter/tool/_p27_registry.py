# -*- coding: utf-8 -*-
"""P2-7：注册表新增 P042 声线漂移症（L5）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\syndrome_registry.dart"
d = open(p, encoding="utf-8").read()

A = (
    "    techniques: ['T007', 'T005', 'T009'],\n"
    "    actions: ['A003', 'A007'],\n"
    "  ),\n"
    "];"
)
N = (
    "    techniques: ['T007', 'T005', 'T009'],\n"
    "    actions: ['A003', 'A007'],\n"
    "  ),\n"
    "  // ── 批次 P2-7（L5 风格声线建层）：P042 ──\n"
    "  SyndromeRecord(\n"
    "    id: 'P042',\n"
    "    name: '声线漂移症',\n"
    "    shortName: '声线漂移症',\n"
    "    keyword: '声线不稳定',\n"
    "    oneLine: '文风随段落漂移、前后声线不统一，读者辨不出这是谁写的',\n"
    "    typeLine: '风格声线失稳，个人风格不统一',\n"
    "    trainingLine: '声线=稳定的句式节奏+词汇偏好+叙述视角选择；漂移=情绪带动文风突变、模仿腔与本色腔混用、对话与叙述声线打架',\n"
    "    type: SyndromeType.expressiveDeficit,\n"
    "    level: SkillLevel.l5,\n"
    "    group: MaxAttemptsGroup.expression,\n"
    "    position: 'global',\n"
    "    techniques: ['T014', 'T023', 'T013'],\n"
    "    actions: ['A009', 'A016'],\n"
    "  ),\n"
    "];"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK registry P042")
