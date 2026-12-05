# -*- coding: utf-8 -*-
"""P1-5：EvaluationReportsStore 附加能力分快照 + provider 传 GrowthService（LF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\evaluation_providers.dart"
data = open(p, "rb").read()
if b"\r\n" in data:
    print("FAIL CRLF"); sys.exit(1)
text = data.decode("utf-8")

# 1. store 构造加 GrowthService
A1 = "  final EvaluationService _service;\n  final AppStateRepository _appStateRepo;\n"
N1 = (
    "  final EvaluationService _service;\n"
    "  final AppStateRepository _appStateRepo;\n"
    "  /// P1-5：能力分快照（与成长页 AbilityChart 同口径）\n"
    "  final GrowthService _growthService;\n"
)
if text.count(A1) != 1:
    print("FAIL A1"); sys.exit(1)
text = text.replace(A1, N1)

A2 = "  EvaluationReportsStore(this._service, this._appStateRepo)\n"
N2 = "  EvaluationReportsStore(this._service, this._appStateRepo, this._growthService)\n"
if text.count(A2) != 1:
    print("FAIL A2"); sys.exit(1)
text = text.replace(A2, N2)

# 2. buildEvaluationReport 附加快照
A3 = "      final evaluation = await _service.computeRoundEvaluation(\n        sessionId,\n        round,\n      );\n      if (evaluation == null) return;\n\n      state = state.copyWith(\n"
N3 = (
    "      final evaluation = await _service.computeRoundEvaluation(\n"
    "        sessionId,\n"
    "        round,\n"
    "      );\n"
    "      if (evaluation == null) return;\n\n"
    "      // P1-5：附加评估时点的全局能力分快照（同口径，非新公式）\n"
    "      final abilityScores = await _growthService.getAbilityScores();\n"
    "      final enriched = EvaluationData(\n"
    "        round: evaluation.round,\n"
    "        trend: evaluation.trend,\n"
    "        trainingCount: evaluation.trainingCount,\n"
    "        passRate: evaluation.passRate,\n"
    "        severityDelta: evaluation.severityDelta,\n"
    "        summaryText: evaluation.summaryText,\n"
    "        syndromeDetails: evaluation.syndromeDetails,\n"
    "        abilityScores: abilityScores,\n"
    "        generatedAt: evaluation.generatedAt,\n"
    "      );\n\n"
    "      state = state.copyWith(\n"
)
if text.count(A3) != 1:
    print("FAIL A3"); sys.exit(1)
text = text.replace(A3, N3)

A4 = "        reports: {...state.reports, messageId: evaluation},\n"
N4 = "        reports: {...state.reports, messageId: enriched},\n"
if text.count(A4) != 1:
    print("FAIL A4"); sys.exit(1)
text = text.replace(A4, N4)

A5 = "      await _appStateRepo.saveEvaluationReport(\n        sessionId,\n        messageId,\n        evaluation,\n      );\n"
N5 = "      await _appStateRepo.saveEvaluationReport(\n        sessionId,\n        messageId,\n        enriched,\n      );\n"
if text.count(A5) != 1:
    print("FAIL A5"); sys.exit(1)
text = text.replace(A5, N5)

# 3. provider 传入
A6 = "      return EvaluationReportsStore(\n        ref.watch(evaluationServiceProvider),\n        AppStateRepository(db),\n      );\n"
N6 = (
    "      return EvaluationReportsStore(\n"
    "        ref.watch(evaluationServiceProvider),\n"
    "        AppStateRepository(db),\n"
    "        GrowthService(db),\n"
    "      );\n"
)
if text.count(A6) != 1:
    print("FAIL A6"); sys.exit(1)
text = text.replace(A6, N6)

# 4. import
if "import '../services/growth_service.dart';" not in text:
    A7 = "import '../services/evaluation_service.dart';"
    if text.count(A7) != 1:
        print("FAIL A7"); sys.exit(1)
    text = text.replace(A7, A7 + "\nimport '../services/growth_service.dart';")

open(p, "wb").write(text.encode("utf-8"))
print("OK store")
