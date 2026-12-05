# -*- coding: utf-8 -*-
"""复现 live2 的 count。"""
p = r"D:\ai-teacher\yuesheng-flutter\test\live_full_loop_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")
a = "final evalStore = EvaluationReportsStore(\n        EvaluationService(diagRepo, studentModelRepo),\n        appStateRepo,\n      );"
print("count rb+decode:", text.count(a))
d2 = open(p, encoding="utf-8").read()
print("count encoding:", d2.count(a))
print("CRLF count:", d.count(b"\r\n"), "LF-only newlines:", d.count(b"\n") - d.count(b"\r\n"))
