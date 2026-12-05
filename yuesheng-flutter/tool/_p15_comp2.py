# -*- coding: utf-8 -*-
"""P1-5：growth_detail_components_test 追加 AbilityProgressChart 用例（LF，重写 C1）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

A = "String _dateStr(DateTime utc) {"
N = (
    "  group('P1-5 AbilityProgressChart', () {\n"
    "    test('#C1 历史 <2 份（或无可比快照）→ 空态引导，不画折线', (tester) async {\n"
    "      tester.view.physicalSize = const Size(800, 1200);\n"
    "      tester.view.devicePixelRatio = 1.0;\n"
    "      addTearDown(tester.view.reset);\n\n"
    "      // 单份评估（带快照）也画不出「进步」→ 空态\n"
    "      final single = [\n"
    "        EvaluationData(\n"
    "          round: 1,\n"
    "          trend: EvaluationTrend.stable,\n"
    "          trainingCount: 0,\n"
    "          passRate: 0.5,\n"
    "          summaryText: 's',\n"
    "          syndromeDetails: const [],\n"
    "          abilityScores: const [\n"
    "            AbilityScore(\n"
    "              dimension: '情节构建',\n"
    "              score: 70,\n"
    "              trend: Trend.stable,\n"
    "              description: 'd',\n"
    "            ),\n"
    "          ],\n"
    "          generatedAt: 1000,\n"
    "        ),\n"
    "      ];\n"
    "      await tester.pumpWidget(\n"
    "        MaterialApp(home: Scaffold(body: AbilityProgressChart(history: single))),\n"
    "      );\n"
    "      await tester.pumpAndSettle();\n\n"
    "      expect(find.text('能力进步曲线'), findsOneWidget);\n"
    "      expect(find.text('暂无进步曲线'), findsOneWidget);\n"
    "      expect(find.byType(CustomPaint), findsNothing);\n"
    "    });\n\n"
    "    test('#C2 ≥2 份评估带快照 → 渲染标题 + 折线画布 + 图例', (tester) async {\n"
    "      tester.view.physicalSize = const Size(800, 1200);\n"
    "      tester.view.devicePixelRatio = 1.0;\n"
    "      addTearDown(tester.view.reset);\n\n"
    "      final history = [\n"
    "        EvaluationData(\n"
    "          round: 1,\n"
    "          trend: EvaluationTrend.stable,\n"
    "          trainingCount: 0,\n"
    "          passRate: 0.5,\n"
    "          summaryText: 's1',\n"
    "          syndromeDetails: const [],\n"
    "          abilityScores: const [\n"
    "            AbilityScore(\n"
    "              dimension: '情节构建',\n"
    "              score: 60,\n"
    "              trend: Trend.stable,\n"
    "              description: 'd',\n"
    "            ),\n"
    "          ],\n"
    "          generatedAt: 1000,\n"
    "        ),\n"
    "        EvaluationData(\n"
    "          round: 2,\n"
    "          trend: EvaluationTrend.improving,\n"
    "          trainingCount: 2,\n"
    "          passRate: 0.8,\n"
    "          summaryText: 's2',\n"
    "          syndromeDetails: const [],\n"
    "          abilityScores: const [\n"
    "            AbilityScore(\n"
    "              dimension: '情节构建',\n"
    "              score: 75,\n"
    "              trend: Trend.improving,\n"
    "              description: 'd',\n"
    "            ),\n"
    "          ],\n"
    "          generatedAt: 2000,\n"
    "        ),\n"
    "      ];\n\n"
    "      await tester.pumpWidget(\n"
    "        MaterialApp(home: Scaffold(body: AbilityProgressChart(history: history))),\n"
    "      );\n"
    "      await tester.pumpAndSettle();\n\n"
    "      expect(find.text('能力进步曲线'), findsOneWidget);\n"
    "      expect(find.byType(CustomPaint), findsOneWidget);\n"
    "      // 图例含维度名\n"
    "      expect(find.text('情节构建'), findsOneWidget);\n"
    "    });\n"
    "  });\n"
    "}\n\n"
)
if text.count(A) != 1:
    A = A.replace("\n", "\r\n")
    N = N.replace("\n", "\r\n")
    if text.count(A) != 1:
        print("FAIL anchor"); sys.exit(1)
text = text.replace(A, N)

# imports
for a, n in [
    ("import 'package:writingcoach/services/growth_service.dart';",
     "import 'package:writingcoach/services/growth_service.dart';\nimport 'package:writingcoach/types/display_types.dart';"),
    ("import 'package:writingcoach/widgets/ability_chart.dart';",
     "import 'package:writingcoach/widgets/ability_chart.dart';\nimport 'package:writingcoach/widgets/ability_progress_chart.dart';"),
]:
    if text.count(a + "\n") == 1:
        text = text.replace(a + "\n", n + "\n")
    elif text.count(a + "\r\n") == 1:
        text = text.replace(a + "\r\n", n + "\r\n")
    else:
        print("FAIL import:", a); sys.exit(1)

open(p, "wb").write(text.encode("utf-8"))
print("OK C1/C2")
