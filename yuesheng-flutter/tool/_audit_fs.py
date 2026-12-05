# -*- coding: utf-8 -*-
# 摸底：lib 下 fontSize 15/17/20/22/10 的位置 + 同 TextStyle 的 fontWeight
import io, re, os, collections

ROOT = r"D:\ai-teacher\yuesheng-flutter\lib"
pat = re.compile(r"fontSize:\s*(15|17|20|22|10)(\D|$)")
fw = re.compile(r"fontWeight:\s*FontWeight\.(\w+)")

rows = []
for dp, _, fns in os.walk(ROOT):
    for fn in fns:
        if not fn.endswith(".dart"):
            continue
        p = os.path.join(dp, fn)
        with io.open(p, "r", encoding="utf-8") as f:
            lines = f.readlines()
        for i, ln in enumerate(lines):
            if not pat.search(ln):
                continue
            val = pat.search(ln).group(1)
            # 向后 8 行内找 fontWeight（同 TextStyle 多行场景）
            weight = None
            for j in range(i, min(i + 8, len(lines))):
                m = fw.search(lines[j])
                if m:
                    weight = m.group(1)
                    break
            rel = os.path.relpath(p, ROOT)
            rows.append((val, weight, rel, i + 1, ln.strip()[:90]))

# 统计
by = collections.Counter((v, w) for v, w, *_ in rows)
print("=== 分类统计（fontSize值, fontWeight）===")
for (v, w), c in sorted(by.items(), key=lambda x: (x[0][0] or "", x[0][1] or "")):
    print(f"{v:>3}  {w or '无weight':<8}  x{c}")

print("\n=== 15 的 weight 分布 ===")
c15 = collections.Counter(w for v, w, *_ in rows if v == "15")
for w, c in c15.items():
    print(f"15 {w or '无weight'} x{c}")

print("\n=== 明细（前 60 条）===")
for r in rows[:60]:
    print(f"{r[2]}:{r[3]}  fontSize {r[0]}  w={r[1] or '-'}  | {r[4]}")
