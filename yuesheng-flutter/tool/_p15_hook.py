# -*- coding: utf-8 -*-
"""P1-5：growth_detail_content 接入能力进步曲线（LF/CRLF 自适应）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\growth_detail_content.dart"
data = open(p, "rb").read()
NL = b"\r\n" if b"\r\n" in data else b"\n"
text = data.decode("utf-8")

A = "        AbilityChart(scores: state.abilityScores),\n        const SizedBox(height: 12),\n        WritingCurveChart(points: state.writingCurve),\n"
N = (
    "        AbilityChart(scores: state.abilityScores),\n"
    "        const SizedBox(height: 12),\n"
    "        // P1-5：能力进步曲线（评估时点能力分快照序列）\n"
    "        AbilityProgressChart(history: state.evaluationHistory),\n"
    "        const SizedBox(height: 12),\n"
    "        WritingCurveChart(points: state.writingCurve),\n"
)
if text.count(A) != 1:
    A = A.replace("\n", "\r\n")
    N = N.replace("\n", "\r\n")
    if text.count(A) != 1:
        print("FAIL anchor"); sys.exit(1)
text = text.replace(A, N)

if "import 'ability_progress_chart.dart';" not in text:
    A2 = "import 'ability_chart.dart';"
    if text.count(A2) != 1:
        print("FAIL import"); sys.exit(1)
    text = text.replace(A2, A2 + "\nimport 'ability_progress_chart.dart';")

open(p, "wb").write(text.encode("utf-8"))
print("OK content hook")
