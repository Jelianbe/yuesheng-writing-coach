# -*- coding: utf-8 -*-
"""P1-5：live_full_loop_test 3 参构造 + import。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\live_full_loop_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

a = "      final evalStore = EvaluationReportsStore(\n        EvaluationService(diagRepo, studentModelRepo),\n        appStateRepo,\n      );"
n = "      final evalStore = EvaluationReportsStore(\n        EvaluationService(diagRepo, studentModelRepo),\n        appStateRepo,\n        GrowthService(db),\n      );"
assert text.count(a) == 1, text.count(a)
text = text.replace(a, n)

if "services/growth_service.dart" not in text:
    a2 = "import 'package:writingcoach/services/evaluation_service.dart';"
    assert text.count(a2) == 1
    text = text.replace(a2, a2 + "\nimport 'package:writingcoach/services/growth_service.dart';")

open(p, "wb").write(text.encode("utf-8"))
print("OK live loop")
