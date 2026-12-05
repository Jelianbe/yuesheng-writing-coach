# -*- coding: utf-8 -*-
"""P1-5：growth_providers 补齐字段/构造/copyWith 参数。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

def rep(a, n):
    global text
    if text.count(a) == 1:
        text = text.replace(a, n); return
    a2 = a.replace("\n", "\r\n")
    n2 = n.replace("\n", "\r\n")
    if text.count(a2) == 1:
        text = text.replace(a2, n2); return
    print("FAIL anchor:", a[:60]); sys.exit(1)

# 字段
rep(
    "  final List<SyndromeTrainingStats> trainingStats; // X-041b：症候-训练通过率聚合（近 30 天）\n  final String? error;\n",
    "  final List<SyndromeTrainingStats> trainingStats; // X-041b：症候-训练通过率聚合（近 30 天）\n"
    "  // P1-5：跨会话评估历史（按 generatedAt 升序）——能力进步曲线数据源\n"
    "  final List<EvaluationData> evaluationHistory;\n"
    "  final String? error;\n",
)
# 构造参数
rep(
    "    this.trainingStats = const [],\n    this.error,\n  });\n",
    "    this.trainingStats = const [],\n"
    "    this.evaluationHistory = const [],\n"
    "    this.error,\n  });\n",
)
# copyWith 参数
rep(
    "    List<SyndromeTrainingStats>? trainingStats,\n    String? error,\n",
    "    List<SyndromeTrainingStats>? trainingStats,\n"
    "    List<EvaluationData>? evaluationHistory,\n"
    "    String? error,\n",
)

open(p, "wb").write(text.encode("utf-8"))
print("OK fields")
