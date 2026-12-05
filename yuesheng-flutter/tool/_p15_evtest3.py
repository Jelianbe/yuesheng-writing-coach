# -*- coding: utf-8 -*-
"""P1-5：evaluation_providers_test 新增快照用例（修 E7 引号）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\providers\evaluation_providers_test.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

A = "  });\n}\n"
N = (
    "  });\n\n"
    "  group('P1-5 能力分快照', () {\n"
    "    test('#E5 buildEvaluationReport 附加评估时点全局能力分（同口径，非新公式）', () async {\n"
    "      final (sessionId, messageId) = await seedSessionWithDiagnosis();\n\n"
    "      await store.buildEvaluationReport(sessionId, messageId);\n\n"
    "      final report = store.state.reports[messageId];\n"
    "      expect(report, isNotNull);\n"
    "      // 附加了六维能力分快照（与 GrowthService.getAbilityScores 同函数产物）\n"
    "      expect(report!.abilityScores, isNotEmpty);\n"
    "      expect(report.abilityScores.length, GrowthService.abilityDimensions.length);\n"
    "      expect(report.abilityScores.first.score, inInclusiveRange(0, 100));\n"
    "    });\n\n"
    "    test('#E6 能力快照随报告落库，重启后仍可读回', () async {\n"
    "      final (sessionId, messageId) = await seedSessionWithDiagnosis();\n"
    "      await store.buildEvaluationReport(sessionId, messageId);\n\n"
    "      final newStore = EvaluationReportsStore(\n"
    "        EvaluationService(diagnosisRepo, studentModelRepo),\n"
    "        appStateRepo,\n"
    "        GrowthService(db),\n"
    "      );\n"
    "      await newStore.restoreForSession(sessionId);\n\n"
    "      final restored = newStore.state.reports[messageId];\n"
    "      expect(restored, isNotNull);\n"
    "      expect(restored!.abilityScores, isNotEmpty);\n"
    "    });\n\n"
    "    test('#E7 旧 JSON（无 abilityScores 键）反序列化 → 空数组，不抛错', () async {\n"
    "      final legacy = EvaluationData.fromJsonString(\n"
    "        '{\"round\":1,\"trend\":\"stable\",\"trainingCount\":0,\"passRate\":0.5,"
    "\"summaryText\":\"旧报告\",\"syndromeDetails\":[],\"generatedAt\":1000}',\n"
    "      );\n"
    "      expect(legacy, isNotNull);\n"
    "      expect(legacy!.abilityScores, isEmpty);\n"
    "    });\n\n"
    "    test('#E8 能力快照序列化往返保真（toJsonString → fromJsonString）', () async {\n"
    "      final (sessionId, messageId) = await seedSessionWithDiagnosis();\n"
    "      await store.buildEvaluationReport(sessionId, messageId);\n\n"
    "      final report = store.state.reports[messageId]!;\n"
    "      final roundTrip = EvaluationData.fromJsonString(report.toJsonString());\n\n"
    "      expect(roundTrip, isNotNull);\n"
    "      expect(roundTrip!.abilityScores.length, report.abilityScores.length);\n"
    "      expect(roundTrip.abilityScores.first.score, report.abilityScores.first.score);\n"
    "      expect(roundTrip.abilityScores.first.dimension, report.abilityScores.first.dimension);\n"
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
print("OK E5-E8")
