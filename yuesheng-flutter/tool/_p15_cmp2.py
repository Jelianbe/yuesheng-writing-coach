# -*- coding: utf-8 -*-
"""对比锚点 2。"""
p = r"D:\ai-teacher\yuesheng-flutter\test\live_full_loop_test.dart"
d = open(p, encoding="utf-8").read()
a = "final evalStore = EvaluationReportsStore(\n        EvaluationService(diagRepo, studentModelRepo),\n        appStateRepo,\n      );"
i = d.find(a[:40])
print("idx:", i)
if i < 0:
    print("prefix not found")
else:
    seg = d[i : i + len(a)]
    print("len:", len(seg), len(a))
    for j in range(min(len(seg), len(a))):
        if seg[j] != a[j]:
            print("DIFF at", j, repr(seg[j]), repr(a[j]))
            break
    else:
        print("EQUAL")
