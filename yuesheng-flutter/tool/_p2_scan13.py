# -*- coding: utf-8 -*-
"""P2 侦察：manual 分片结构（索引表/类型速查/技法映射）+ A 动作定义。"""
import re, glob, os

base = r"D:\ai-teacher\yuesheng-flutter\lib\services"

# manual 分片标题结构
for f in sorted(glob.glob(base + r"\syndrome_kb_content_manual_*.dart")):
    d = open(f, encoding="utf-8").read()
    heads = re.findall(r"^#{2,3} ([^\n]+)", d, re.M)
    print(os.path.basename(f), "len", len(d))
    print("   ", " | ".join(h[:36] for h in heads[:10]))
    if len(heads) > 10:
        print("    ...", " | ".join(h[:36] for h in heads[-6:]))

# A 动作定义位置
print("\n=== A 动作 ===")
for f in sorted(glob.glob(base + r"\*.dart")):
    d = open(f, encoding="utf-8", errors="ignore").read()
    if "A001" in d and "A007" in d and ("action" in os.path.basename(f) or "skill" in os.path.basename(f)):
        print(os.path.basename(f))
        for m in re.finditer(r"A00[0-9]", d):
            pass
