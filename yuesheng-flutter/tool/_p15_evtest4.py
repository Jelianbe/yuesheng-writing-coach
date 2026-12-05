# -*- coding: utf-8 -*-
"""P1-5：listAllEvaluationReports 跨会话聚合测试（LF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\providers\evaluation_providers_test.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

A = "  });\n}\n"
N = (
    "  });\n\n"
    "  group('P1-5 跨会话能力历史', () {\n"
    "    test('#E9 listAllEvaluationReports 跨会话聚合 + 按 generatedAt 升序', () async {\n"
    "      final (s1, m1) = await seedSessionWithDiagnosis();\n"
    "      await store.buildEvaluationReport(s1, m1);\n"
    "      final (s2, m2) = await seedSessionWithDiagnosis();\n"
    "      await store.buildEvaluationReport(s2, m2);\n\n"
    "      final all = await appStateRepo.listAllEvaluationReports();\n\n"
    "      expect(all.length, 2);\n"
    "      expect(all[0].generatedAt, lessThanOrEqualTo(all[1].generatedAt));\n"
    "    });\n"
    "  });\n"
    "}\n"
)
if text.count(A) != 1:
    A = A.replace("\n", "\r\n")
    N = N.replace("\n", "\r\n")
    if text.count(A) != 1:
        print("FAIL tail"); sys.exit(1)
text = text.replace(A, N)
open(p, "wb").write(text.encode("utf-8"))
print("OK E9")
