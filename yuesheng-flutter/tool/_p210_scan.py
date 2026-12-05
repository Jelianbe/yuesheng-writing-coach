# -*- coding: utf-8 -*-
"""P2-10 侦察：growth_service 的 phaseRow 解析 + GrowthState 构造全貌。"""
import re

d = open(r"D:\ai-teacher\yuesheng-flutter\lib\services\growth_service.dart", encoding="utf-8").read()
i = d.find("final phaseRow = await")
print(d[i:i + 900])

print("===== GrowthState copyWith + 构造 =====\n")
d2 = open(r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart", encoding="utf-8").read()
j = d2.find("GrowthState copyWith")
print(d2[j:j + 1600])
