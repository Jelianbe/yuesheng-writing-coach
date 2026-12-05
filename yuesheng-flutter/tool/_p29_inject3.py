# -*- coding: utf-8 -*-
"""P2-9c：预算表 + chat_service 接线（injector 已由 _p29_inject2 完成）。"""
import sys

BT = r"D:\ai-teacher\yuesheng-flutter\lib\config\token_budget_table.dart"
CS = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"

d = open(BT, encoding="utf-8").read()
A2 = "  static const String skillLevel = '学员技能层级软引导';"
N2 = "  static const String skillLevel = '学员技能层级软引导';\n  static const String reviewSchedule = '症候复习调度（FSRS）';"
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)
A3 = (
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.outputConstraints,"
)
N3 = (
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.reviewSchedule,\n"
    "      worstCaseTokens: 500, // P2-9：FSRS 调度段（≤2 到期 + ≤3 临期）\n"
    "      degradePriority: 3,\n"
    "    ),\n"
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.outputConstraints,"
)
assert d.count(A3) == 1, d.count(A3)
d = d.replace(A3, N3)
open(BT, "w", encoding="utf-8", newline="\n").write(d)
print("OK budget table")

d = open(CS, encoding="utf-8").read()
A4 = (
    "    required List<ActiveProblemView> activeProblems,\n"
    "    required TeachingSubphase? currentSubphase,\n"
    "    required BeginnerLevel? beginnerLevel,\n"
    "  }) async {"
)
N4 = (
    "    required List<ActiveProblemView> activeProblems,\n"
    "    required TeachingSubphase? currentSubphase,\n"
    "    required BeginnerLevel? beginnerLevel,\n"
    "    required TeachingPhase phase,\n"
    "  }) async {"
)
assert d.count(A4) == 1, d.count(A4)
d = d.replace(A4, N4)

A5 = "    await _messageInjector.injectDiagnosisLock("
N5 = (
    "    // P2-9：FSRS 复习调度（P3 档，activeProblems 数据与注入同源）\n"
    "    await _messageInjector.injectReviewSchedule(\n"
    "      sessionId: sessionId,\n"
    "      phase: phase,\n"
    "      messages: messages,\n"
    "      markStage: markStage,\n"
    "    );\n"
    "    await _messageInjector.injectDiagnosisLock("
)
assert d.count(A5) == 1, d.count(A5)
d = d.replace(A5, N5)

A6 = (
    "      activeProblems: loaded.activeProblems,\n"
    "      currentSubphase: loaded.currentSubphase,\n"
    "      beginnerLevel: loaded.beginnerLevel,\n"
    "    );\n"
    "    return ("
)
N6 = (
    "      activeProblems: loaded.activeProblems,\n"
    "      currentSubphase: loaded.currentSubphase,\n"
    "      beginnerLevel: loaded.beginnerLevel,\n"
    "      phase: loaded.effectivePhase,\n"
    "    );\n"
    "    return ("
)
assert d.count(A6) == 1, d.count(A6)
d = d.replace(A6, N6)
open(CS, "w", encoding="utf-8", newline="\n").write(d)
print("OK chat_service")
