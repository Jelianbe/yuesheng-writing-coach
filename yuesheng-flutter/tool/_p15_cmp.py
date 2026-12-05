# -*- coding: utf-8 -*-
"""对比锚点。"""
p = r"D:\ai-teacher\yuesheng-flutter\test\live_full_loop_test.dart"
d = open(p, encoding="utf-8").read()
a = "      final evalStore = EvaluationReportsStore(\n        EvaluationService(diagRepo, studentModelRepo),\n        appStateRepo,\n      );"
print("len a:", len(a))
i = d.find("final evalStore = EvaluationReportsStore(")
seg = d[i : i + len(a)]
print("len seg:", len(seg))
print("equal:", seg == a)
for j in range(min(len(seg), len(a))):
    if seg[j] != a[j]:
        print("DIFF at", j, repr(seg[j]), repr(a[j]))
        break
print("bytes a:", repr(a[:60]))
print("bytes d:", repr(seg[:60]))
