# -*- coding: utf-8 -*-
"""P1-5：growth_providers 续 A5-A8。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\providers\growth_providers.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

def rep(a, n):
    global text
    if text.count(a) != 1:
        a2 = a.replace("\n", "\r\n")
        n2 = n.replace("\n", "\r\n")
        if text.count(a2) != 1:
            print("FAIL anchor:", a[:60]); sys.exit(1)
        text = text.replace(a2, n2)
        return
    text = text.replace(a, n)

# A5：loadGrowthData 加第 11 项
rep(
    "        // 10. 症候-训练通过率聚合（X-041b，近 30 天）\n        growthService.getSyndromeTrainingStats(),\n      ]);\n",
    "        // 10. 症候-训练通过率聚合（X-041b，近 30 天）\n"
    "        growthService.getSyndromeTrainingStats(),\n"
    "        // 11. 跨会话评估历史（P1-5 能力进步曲线）\n"
    "        AppStateRepository(db).listAllEvaluationReports(),\n"
    "      ]);\n",
)

# A6：结果解包
rep(
    "      final trainingStats = results[9] as List<SyndromeTrainingStats>;\n",
    "      final trainingStats = results[9] as List<SyndromeTrainingStats>;\n"
    "      final evaluationHistory = results[10] as List<EvaluationData>;\n",
)

# A7：copyWith 赋值
rep(
    "      trainingStats: trainingStats,\n      isLoading: false,\n",
    "      trainingStats: trainingStats,\n"
    "      evaluationHistory: evaluationHistory,\n"
    "      isLoading: false,\n",
)

# A8：imports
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
print("OK A5-A8")
