# -*- coding: utf-8 -*-
"""P1-5：EvaluationReportsStore 附加能力分快照 + provider 传 GrowthService（CRLF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\evaluation_providers.dart"
data = open(p, "rb").read()
if b"\r\n" not in data:
    print("FAIL LF"); sys.exit(1)
text = data.decode("utf-8")
NL = "\r\n"

def rep(a, n):
    global text
    if text.count(a) != 1:
        print("FAIL anchor:", a[:60]); sys.exit(1)
    text = text.replace(a, n)

# 1. store 字段
rep(
    "  final EvaluationService _service;" + NL + "  final AppStateRepository _appStateRepo;" + NL,
    "  final EvaluationService _service;" + NL
    + "  final AppStateRepository _appStateRepo;" + NL
    + "  /// P1-5：能力分快照（与成长页 AbilityChart 同口径）" + NL
    + "  final GrowthService _growthService;" + NL,
)
rep(
    "  EvaluationReportsStore(this._service, this._appStateRepo)" + NL,
    "  EvaluationReportsStore(this._service, this._appStateRepo, this._growthService)" + NL,
)

# 2. 附加快照
rep(
    "      final evaluation = await _service.computeRoundEvaluation(" + NL
    + "        sessionId," + NL
    + "        round," + NL
    + "      );" + NL
    + "      if (evaluation == null) return;" + NL
    + NL
    + "      state = state.copyWith(" + NL,
    "      final evaluation = await _service.computeRoundEvaluation(" + NL
    + "        sessionId," + NL
    + "        round," + NL
    + "      );" + NL
    + "      if (evaluation == null) return;" + NL
    + NL
    + "      // P1-5：附加评估时点的全局能力分快照（同口径，非新公式）" + NL
    + "      final abilityScores = await _growthService.getAbilityScores();" + NL
    + "      final enriched = EvaluationData(" + NL
    + "        round: evaluation.round," + NL
    + "        trend: evaluation.trend," + NL
    + "        trainingCount: evaluation.trainingCount," + NL
    + "        passRate: evaluation.passRate," + NL
    + "        severityDelta: evaluation.severityDelta," + NL
    + "        summaryText: evaluation.summaryText," + NL
    + "        syndromeDetails: evaluation.syndromeDetails," + NL
    + "        abilityScores: abilityScores," + NL
    + "        generatedAt: evaluation.generatedAt," + NL
    + "      );" + NL
    + NL
    + "      state = state.copyWith(" + NL,
)
rep(
    "        reports: {...state.reports, messageId: evaluation}," + NL,
    "        reports: {...state.reports, messageId: enriched}," + NL,
)
rep(
    "      await _appStateRepo.saveEvaluationReport(" + NL
    + "        sessionId," + NL
    + "        messageId," + NL
    + "        evaluation," + NL
    + "      );" + NL,
    "      await _appStateRepo.saveEvaluationReport(" + NL
    + "        sessionId," + NL
    + "        messageId," + NL
    + "        enriched," + NL
    + "      );" + NL,
)

# 3. provider
rep(
    "      return EvaluationReportsStore(" + NL
    + "        ref.watch(evaluationServiceProvider)," + NL
    + "        AppStateRepository(db)," + NL
    + "      );" + NL,
    "      return EvaluationReportsStore(" + NL
    + "        ref.watch(evaluationServiceProvider)," + NL
    + "        AppStateRepository(db)," + NL
    + "        GrowthService(db)," + NL
    + "      );" + NL,
)

# 4. import
if "import '../services/growth_service.dart';" not in text:
    rep(
        "import '../services/evaluation_service.dart';" + NL,
        "import '../services/evaluation_service.dart';" + NL
        + "import '../services/growth_service.dart';" + NL,
    )

open(p, "wb").write(text.encode("utf-8"))
print("OK store CRLF")
