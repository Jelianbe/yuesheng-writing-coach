# -*- coding: utf-8 -*-
"""P1-5：GrowthState 加 evaluationHistory + loadGrowthData 加载（LF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart"
data = open(p, "rb").read()
NL = b"\r\n" if b"\r\n" in data else b"\n"
text = data.decode("utf-8")
nl = NL.decode()

def rep(a, n):
    global text
    if text.count(a) != 1:
        a2 = a.replace("\n", "\r\n")
        n2 = n.replace("\n", "\r\n")
        if text.count(a2) != 1:
            print("FAIL anchor:", a[:60]); sys.exit(1)
        return text.replace(a2, n2)
    return text.replace(a, n)

# 1. GrowthState 字段
A1 = "  final List<SyndromeTrainingStats> trainingStats; // X-041b：症候-训练通过率聚合（近 30 天）\n  final String? error;\n"
N1 = (
    "  final List<SyndromeTrainingStats> trainingStats; // X-041b：症候-训练通过率聚合（近 30 天）\n"
    "  // P1-5：跨会话评估历史（按 generatedAt 升序）——能力进步曲线数据源\n"
    "  final List<EvaluationData> evaluationHistory;\n"
    "  final String? error;\n"
)
if text.count(A1) == 1:
    text = text.replace(A1, N1)
elif text.count(A1.replace("\n", "\r\n")) == 1:
    text = text.replace(A1.replace("\n", "\r\n"), N1.replace("\n", "\r\n"))
else:
    print("FAIL A1"); sys.exit(1)

# 2. 构造参数
A2 = "    this.trainingStats = const [],\n    this.error,\n  });\n"
N2 = (
    "    this.trainingStats = const [],\n"
    "    this.evaluationHistory = const [],\n"
    "    this.error,\n  });\n"
)
if text.count(A2) == 1:
    text = text.replace(A2, N2)
elif text.count(A2.replace("\n", "\r\n")) == 1:
    text = text.replace(A2.replace("\n", "\r\n"), N2.replace("\n", "\r\n"))
else:
    print("FAIL A2"); sys.exit(1)

# 3. copyWith 参数
A3 = "    List<SyndromeTrainingStats>? trainingStats,\n    String? error,\n"
N3 = (
    "    List<SyndromeTrainingStats>? trainingStats,\n"
    "    List<EvaluationData>? evaluationHistory,\n"
    "    String? error,\n"
)
if text.count(A3) == 1:
    text = text.replace(A3, N3)
elif text.count(A3.replace("\n", "\r\n")) == 1:
    text = text.replace(A3.replace("\n", "\r\n"), N3.replace("\n", "\r\n"))
else:
    print("FAIL A3"); sys.exit(1)

# 4. copyWith 赋值
A4 = "      trainingStats: trainingStats ?? this.trainingStats,\n      error: error ?? this.error,\n"
N4 = (
    "      trainingStats: trainingStats ?? this.trainingStats,\n"
    "      evaluationHistory: evaluationHistory ?? this.evaluationHistory,\n"
    "      error: error ?? this.error,\n"
)
if text.count(A4) == 1:
    text = text.replace(A4, N4)
elif text.count(A4.replace("\n", "\r\n")) == 1:
    text = text.replace(A4.replace("\n", "\r\n"), N4.replace("\n", "\r\n"))
else:
    print("FAIL A4"); sys.exit(1)

# 5. loadGrowthData：第 11 项加载
A5 = "        // 10. 症候-训练通过率聚合（X-041b，近 30 天）\n        growthService.getSyndromeTrainingStats(),\n      ]);\n"
N5 = (
    "        // 10. 症候-训练通过率聚合（X-041b，近 30 天）\n"
    "        growthService.getSyndromeTrainingStats(),\n"
    "        // 11. 跨会话评估历史（P1-5 能力进步曲线）\n"
    "        AppStateRepository(db).listAllEvaluationReports(),\n"
    "      ]);\n"
)
if text.count(A5) == 1:
    text = text.replace(A5, N5)
elif text.count(A5.replace("\n", "\r\n")) == 1:
    text = text.replace(A5.replace("\n", "\r\n"), N5.replace("\n", "\r\n"))
else:
    print("FAIL A5"); sys.exit(1)

# 6. 结果解包：加 evaluationHistory 赋值
A6 = "      final trainingStats = results[9] as List<SyndromeTrainingStats>;\n"
N6 = (
    "      final trainingStats = results[9] as List<SyndromeTrainingStats>;\n"
    "      final evaluationHistory = results[10] as List<EvaluationData>;\n"
)
if text.count(A6) == 1:
    text = text.replace(A6, N6)
elif text.count(A6.replace("\n", "\r\n")) == 1:
    text = text.replace(A6.replace("\n", "\r\n"), N6.replace("\n", "\r\n"))
else:
    print("FAIL A6"); sys.exit(1)

# 7. state = state.copyWith 补字段
A7 = "      trainingStats: trainingStats,\n      isLoading: false,\n"
N7 = (
    "      trainingStats: trainingStats,\n"
    "      evaluationHistory: evaluationHistory,\n"
    "      isLoading: false,\n"
)
if text.count(A7) == 1:
    text = text.replace(A7, N7)
elif text.count(A7.replace("\n", "\r\n")) == 1:
    text = text.replace(A7.replace("\n", "\r\n"), N7.replace("\n", "\r\n"))
else:
    print("FAIL A7"); sys.exit(1)

# 8. import EvaluationData + AppStateRepository
for a, n in [
    ("import '../data/repositories/diagnosis_repository.dart';",
     "import '../data/repositories/app_state_repository.dart';\nimport '../data/repositories/diagnosis_repository.dart';"),
    ("import '../types/teaching_types.dart';",
     "import '../types/display_types.dart';\nimport '../types/teaching_types.dart';"),
]:
    if text.count(a + "\n") == 1:
        text = text.replace(a + "\n", n + "\n")
    elif text.count(a + "\r\n") == 1:
        text = text.replace(a + "\r\n", n + "\r\n")
    else:
        print("FAIL import:", a); sys.exit(1)

open(p, "wb").write(text.encode("utf-8"))
print("OK growth_providers")
