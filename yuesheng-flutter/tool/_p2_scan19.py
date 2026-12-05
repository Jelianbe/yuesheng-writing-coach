# -*- coding: utf-8 -*-
"""P2 侦察：growth_providers 依赖与 load 结构 + StateTransitionInput 调用方。"""
import re

base = r"D:\ai-teacher\yuesheng-flutter\lib"
d = open(base + r"\providers\growth_providers.dart", encoding="utf-8").read()
print("=== imports ===")
for m in re.finditer(r"import '([^']+)';", d):
    print(" ", m.group(1))
print("\n=== Future.wait 上下文 ===")
i = d.find("Future.wait")
print(d[i - 400:i + 1600])
