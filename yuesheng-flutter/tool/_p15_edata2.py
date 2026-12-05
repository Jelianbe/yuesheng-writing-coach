# -*- coding: utf-8 -*-
"""P1-5：display_types EvaluationData 修改（分步写盘）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\types\display_types.dart"
data = open(p, "rb").read()
text = data.decode("utf-8")

def rep(a, n):
    global text
    if text.count(a) != 1:
        a2 = a.replace("\n", "\r\n")
        n2 = n.replace("\n", "\r\n")
        if text.count(a2) != 1:
            print("FAIL anchor:", a[:60]); sys.exit(1)
        text = text.replace(a2, n2); return
    text = text.replace(a, n)

rep(
    "  /// 报告生成时间\n  final int generatedAt;\n",
    "  /// P1-5：评估时点的全局六大能力分快照（与成长页 AbilityChart 同口径）。\n"
    "  /// 旧报告反序列化后为空数组——不编造历史分数。\n"
    "  final List<AbilityScore> abilityScores;\n\n"
    "  /// 报告生成时间\n  final int generatedAt;\n",
)
rep(
    "    required this.syndromeDetails,\n    required this.generatedAt,\n  });\n",
    "    required this.syndromeDetails,\n"
    "    this.abilityScores = const [],\n"
    "    required this.generatedAt,\n  });\n",
)
rep(
    "    'syndromeDetails': syndromeDetails.map((d) => d.toJson()).toList(),\n    'generatedAt': generatedAt,\n  });\n",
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
    "    'generatedAt': generatedAt,\n  });\n",
)
rep(
    "      return EvaluationData(\n        round: (decoded['round'] as num?)?.toInt() ?? 0,\n",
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
    "        round: (decoded['round'] as num?)?.toInt() ?? 0,\n",
)
rep(
    "        syndromeDetails: details,\n        generatedAt: (decoded['generatedAt'] as num?)?.toInt() ?? 0,\n      );\n",
    "        syndromeDetails: details,\n"
    "        abilityScores: abilityScores,\n"
    "        generatedAt: (decoded['generatedAt'] as num?)?.toInt() ?? 0,\n"
    "      );\n",
)

open(p, "wb").write(text.encode("utf-8"))
print("OK EvaluationData persisted")
