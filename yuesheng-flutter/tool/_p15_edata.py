# -*- coding: utf-8 -*-
"""P1-5：EvaluationData 加 abilityScores + 序列化（LF 假定，自适应 CRLF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\types\display_types.dart"
data = open(p, "rb").read()
NL = b"\r\n" if b"\r\n" in data else b"\n"
text = data.decode("utf-8")

# 1. 字段
A1 = "  /// 报告生成时间\n  final int generatedAt;\n"
N1 = (
    "  /// P1-5：评估时点的全局六大能力分快照（与成长页 AbilityChart 同口径）。\n"
    "  /// 旧报告反序列化后为空数组——不编造历史分数。\n"
    "  final List<AbilityScore> abilityScores;\n\n"
    "  /// 报告生成时间\n  final int generatedAt;\n"
)
if text.count(A1) != 1:
    A1 = A1.replace("\n", "\r\n")
    N1 = N1.replace("\n", "\r\n")
    if text.count(A1) != 1:
        print("FAIL A1"); sys.exit(1)
text = text.replace(A1, N1)

# 2. 构造参数
A2 = "    required this.syndromeDetails,\n    required this.generatedAt,\n  });\n"
N2 = (
    "    required this.syndromeDetails,\n"
    "    this.abilityScores = const [],\n"
    "    required this.generatedAt,\n"
    "  });\n"
)
if text.count(A2) != 1:
    A2 = A2.replace("\n", "\r\n")
    N2 = N2.replace("\n", "\r\n")
    if text.count(A2) != 1:
        print("FAIL A2"); sys.exit(1)
text = text.replace(A2, N2)

# 3. toJson
A3 = "    'syndromeDetails': syndromeDetails.map((d) => d.toJson()).toList(),\n    'generatedAt': generatedAt,\n  });\n"
N3 = (
    "    'syndromeDetails': syndromeDetails.map((d) => d.toJson()).toList(),\n"
    "    'abilityScores': abilityScores\n"
    "        .map(\n"
    "          (a) => {\n"
    "            'dimension': a.dimension,\n"
    "            'score': a.score,\n"
    "            'trend': a.trend.value,\n"
    "            'description': a.description,\n"
    "          },\n"
    "        )\n"
    "        .toList(),\n"
    "    'generatedAt': generatedAt,\n  });\n"
)
if text.count(A3) != 1:
    A3 = A3.replace("\n", "\r\n")
    N3 = N3.replace("\n", "\r\n")
    if text.count(A3) != 1:
        print("FAIL A3"); sys.exit(1)
text = text.replace(A3, N3)

# 4. fromJson：解析 abilityScores
A4 = "      return EvaluationData(\n        round: (decoded['round'] as num?)?.toInt() ?? 0,\n"
N4 = (
    "      final scoresRaw = decoded['abilityScores'];\n"
    "      final abilityScores = <AbilityScore>[];\n"
    "      if (scoresRaw is List) {\n"
    "        for (final s in scoresRaw) {\n"
    "          if (s is! Map<String, dynamic>) continue;\n"
    "          final trend = Trend.fromString(s['trend'] as String? ?? '');\n"
    "          abilityScores.add(\n"
    "            AbilityScore(\n"
    "              dimension: s['dimension'] as String? ?? '',\n"
    "              score: (s['score'] as num?)?.toInt() ?? 0,\n"
    "              trend: trend,\n"
    "              description: s['description'] as String? ?? '',\n"
    "            ),\n"
    "          );\n"
    "        }\n"
    "      }\n"
    "      return EvaluationData(\n"
    "        round: (decoded['round'] as num?)?.toInt() ?? 0,\n"
)
if text.count(A4) != 1:
    A4 = A4.replace("\n", "\r\n")
    N4 = N4.replace("\n", "\r\n")
    if text.count(A4) != 1:
        print("FAIL A4"); sys.exit(1)
text = text.replace(A4, N4)

# 5. fromJson 构造里补 abilityScores
A5 = "        syndromeDetails: details,\n        generatedAt: (decoded['generatedAt'] as num?)?.toInt() ?? 0,\n      );\n"
N5 = (
    "        syndromeDetails: details,\n"
    "        abilityScores: abilityScores,\n"
    "        generatedAt: (decoded['generatedAt'] as num?)?.toInt() ?? 0,\n"
    "      );\n"
)
if text.count(A5) != 1:
    A5 = A5.replace("\n", "\r\n")
    N5 = N5.replace("\n", "\r\n")
    if text.count(A5) != 1:
        print("FAIL A5"); sys.exit(1)
text = text.replace(A5, N5)

# 6. import AbilityScore + Trend
if "import '../services/growth_service.dart';" not in text:
    anchor = None
    for cand in [
        "import '../types/teaching_types.dart';\n",
        "import 'teaching_types.dart';\n",
    ]:
        if cand in text:
            anchor = cand
            break
    if anchor is None:
        print("FAIL import anchor"); sys.exit(1)
    text = text.replace(anchor, anchor + "import '../services/growth_service.dart';\n")

open(p, "wb").write(text.encode("utf-8"))
print("OK EvaluationData")
