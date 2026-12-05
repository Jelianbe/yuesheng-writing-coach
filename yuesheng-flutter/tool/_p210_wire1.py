# -*- coding: utf-8 -*-
"""P2-10：三轴收束接线（growth_service / growth_providers / focus_card_builder / growth_page / focus_card）。"""
import sys

GS = r"D:\ai-teacher\yuesheng-flutter\lib\services\growth_service.dart"
GP = r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart"
FB = r"D:\ai-teacher\yuesheng-flutter\lib\services\focus_card_builder.dart"
GPG = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\growth_page.dart"
FC = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\focus_card.dart"

# ── 1. growth_service：GrowthOverview 加 currentBeginnerLevel ──
d = open(GS, encoding="utf-8").read()
A = "  final TeachingPhase currentPhase;\n  final int writingDays;"
N = (
    "  final TeachingPhase currentPhase;\n"
    "  /// P2-10：零基础 N 系坐标（teaching_state 最新行；无记录为 null）\n"
    "  final BeginnerLevel? currentBeginnerLevel;\n"
    "  final int writingDays;"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
A = "    required this.currentPhase,\n    required this.writingDays,"
N = "    required this.currentPhase,\n    this.currentBeginnerLevel,\n    required this.writingDays,"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

# 读 beginner_level
A = "    final phaseRow = await (_db.customSelect(\n      'SELECT current_phase AS phase FROM teaching_state '\n      'ORDER BY updated_at DESC LIMIT 1',\n    )).getSingleOrNull();"
N = (
    "    final phaseRow = await (_db.customSelect(\n"
    "      'SELECT current_phase AS phase, beginner_level AS beginner '\n"
    "      'FROM teaching_state '\n"
    "      'ORDER BY updated_at DESC LIMIT 1',\n"
    "    )).getSingleOrNull();"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(GS, "w", encoding="utf-8", newline="\n").write(d)
print("OK growth_service 1")

# ── 2. growth_providers：GrowthState 加 beginnerLevel ──
d = open(GP, encoding="utf-8").read()
A = "  final GrowthOverview? overview;\n  final List<AbilityScore> abilityScores;"
N = "  final GrowthOverview? overview;\n  final BeginnerLevel? beginnerLevel; // P2-10：N 系坐标（由 overview 派生）\n  final List<AbilityScore> abilityScores;"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
A = "    this.overview,\n    this.abilityScores = const [],"
N = "    this.overview,\n    this.beginnerLevel,\n    this.abilityScores = const [],"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
A = "    GrowthOverview? overview,\n    List<AbilityScore>? abilityScores,"
N = "    GrowthOverview? overview,\n    BeginnerLevel? beginnerLevel,\n    List<AbilityScore>? abilityScores,"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
A = "      overview: overview ?? this.overview,\n      abilityScores: abilityScores ?? this.abilityScores,"
N = "      overview: overview ?? this.overview,\n      beginnerLevel: beginnerLevel ?? this.beginnerLevel,\n      abilityScores: abilityScores ?? this.abilityScores,"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
# 全量重建
A = "        overview: overview,\n        abilityScores: abilityScores,"
N = "        overview: overview,\n        beginnerLevel: overview.currentBeginnerLevel,\n        abilityScores: abilityScores,"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(GP, "w", encoding="utf-8", newline="\n").write(d)
print("OK growth_providers 2")
