# -*- coding: utf-8 -*-
"""P2 侦察：buildTransitionInput 签名 + 调用方 + getTeachingState 返回。"""
import re, os

base = r"D:\ai-teacher\yuesheng-flutter\lib"

d = open(base + r"\services\training_input_builder.dart", encoding="utf-8").read()
i = d.find("TransitionInput buildTransitionInput")
if i < 0:
    for m in re.finditer(r"buildTransitionInput", d):
        print("hit", m.start(), d[max(0, m.start() - 200):m.start() + 500])
        break
else:
    print(d[i:i + 900])

print("\n=== 调用方 ===")
for root, dirs, files in os.walk(base):
    for f in files:
        if not f.endswith(".dart"):
            continue
        p = os.path.join(root, f)
        dd = open(p, encoding="utf-8", errors="ignore").read()
        if "buildTransitionInput(" in dd:
            print(" ", p.replace("lib/", ""))
            j = dd.find("buildTransitionInput(")
            print("   ", dd[max(0, j - 300):j + 200].replace("\n", " ")[:480])

print("\n=== TeachingStateRow ===")
d3 = open(base + r"\data\repositories\teaching_state_repository.dart", encoding="utf-8").read()
i3 = d3.find("class TeachingStateRow")
print(d3[i3:i3 + 700])
