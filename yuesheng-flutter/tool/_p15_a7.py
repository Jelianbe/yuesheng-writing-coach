# -*- coding: utf-8 -*-
"""P1-5：growth_providers A7 修正锚点。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

a = "        trainingStats: trainingStats,\n      );"
n = "        trainingStats: trainingStats,\n        evaluationHistory: evaluationHistory,\n      );"
if text.count(a) != 1:
    a = a.replace("\n", "\r\n")
    n = n.replace("\n", "\r\n")
    if text.count(a) != 1:
        print("FAIL A7"); sys.exit(1)
text = text.replace(a, n)
open(p, "wb").write(text.encode("utf-8"))
print("OK A7")
