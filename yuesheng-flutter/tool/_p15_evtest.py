# -*- coding: utf-8 -*-
"""P1-5：evaluation_providers_test 构造 + 新增快照用例（LF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\providers\evaluation_providers_test.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

A = "    store = EvaluationReportsStore(\n      EvaluationService(diagnosisRepo, studentModelRepo),\n      appStateRepo,\n    );\n"
N = (
    "    store = EvaluationReportsStore(\n"
    "      EvaluationService(diagnosisRepo, studentModelRepo),\n"
    "      appStateRepo,\n"
    "      GrowthService(db),\n"
    "    );\n"
)
if text.count(A) != 1:
    A = A.replace("\n", "\r\n")
    N = N.replace("\n", "\r\n")
    if text.count(A) != 1:
        print("FAIL ctor anchor"); sys.exit(1)
text = text.replace(A, N)

# import GrowthService
if "import 'package:writingcoach/services/growth_service.dart';" not in text:
    A2 = "import 'package:writingcoach/services/evaluation_service.dart';"
    if text.count(A2) != 1:
        print("FAIL import anchor"); sys.exit(1)
    text = text.replace(A2, A2 + "\nimport 'package:writingcoach/services/growth_service.dart';")

open(p, "wb").write(text.encode("utf-8"))
print("OK ctor")
