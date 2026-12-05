# -*- coding: utf-8 -*-
"""P0-1：抽 masteryEvidenceSatisfiedFromRow 顶层纯函数（CRLF）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\evaluation_service.dart"
data = open(p, "rb").read()
if b"\r\n" not in data:
    print("FAIL not CRLF"); sys.exit(1)
NL = b"\r\n"

# 1. _masteryEvidenceSatisfied 方法体瘦身（row 判定 → 顶层函数）
A1 = (
    b"      final row = latest.first;" + NL
    + b"      final hasExplanation =" + NL
    + b"          row.explanationText?.trim().isNotEmpty ?? false;" + NL
    + b"      final hasTransfer = row.transferText?.trim().isNotEmpty ?? false;" + NL
    + b"      if (row.confidenceRating == null &&" + NL
    + b"          !hasExplanation &&" + NL
    + b"          !hasTransfer) {" + NL
    + b"        return true; // \xe6\x97\xa0\xe8\x87\xaa\xe8\xaf\x84 \xe2\x86\x92 \xe6\x94\xbe\xe8\xa1\x8c" + NL
    + b"      }" + NL
    + b"      final evidence = MasteryEvidence(" + NL
    + b"        explanation: ExplanationEvidence(" + NL
    + b"          validCount: _countExplanationItems(row.explanationText)," + NL
    + b"        )," + NL
    + b"        confidence: ConfidenceEvidence(" + NL
    + b"          rating: row.confidenceRating ?? 0," + NL
    + b"        )," + NL
    + b"        nearTransfer: NearTransferEvidence(" + NL
    + b"          scenarioCount: hasTransfer ? 1 : 0," + NL
    + b"        )," + NL
    + b"      );" + NL
    + b"      return evaluateMasteryEvidence(evidence).passed;"
)
N1 = (
    b"      return masteryEvidenceSatisfiedFromRow(latest.first);"
)
if data.count(A1) != 1:
    print("FAIL body"); sys.exit(1)
data = data.replace(A1, N1)

# 2. _countExplanationItems 私有方法 → 顶层 countExplanationItems（类内移除）
A2 = (
    b"  /// \xe8\xa7\xa3\xe9\x87\x8a\xe6\x96\x87\xe6\x9c\xac\xe7\x9a\x84\xe6\x9c\x89\xe6\x95\x88\xe6\x9d\xa1\xe7\x9b\xae\xe8\xae\xa1\xe6\x95\xb0\xef\xbc\x9a\xe6\x8c\x89\xe4\xb8\xad\xe6\x96\x87\xe5\x8f\xa5\xe5\x8f\xb7\xe6\x97\x8f/\xe6\x8d\xa2\xe8\xa1\x8c/\xe5\x88\x86\xe5\x8f\xb7\xe5\x88\x87\xe5\x88\x86\xef\xbc\x8c\xe7\xa9\xba\xe6\xae\xb5\xe4\xb8\x8d\xe8\xae\xa1\xe3\x80\x82" + NL
    + b"  int _countExplanationItems(String? text) {" + NL
    + b"    if (text == null) return 0;" + NL
    + b"    final trimmed = text.trim();" + NL
    + b"    if (trimmed.isEmpty) return 0;" + NL
    + b"    return trimmed" + NL
    + b"        .split(RegExp(r'[\xe3\x80\x82\xef\xbc\x81\xef\xbc\x9f\xef\xbc\x9b\\n;!?]'))" + NL
    + b"        .where((s) => s.trim().isNotEmpty)" + NL
    + b"        .length;" + NL
    + b"  }" + NL
)
if data.count(A2) != 1:
    print("FAIL count method"); sys.exit(1)
data = data.replace(A2, b"")

# 3. 类尾（最后一个 `}` 后）加顶层函数
A3 = b"    return best;\r\n  }\r\n}\r\n"
N3 = (
    b"    return best;\r\n"
    b"  }\r\n"
    b"}\r\n"
    b"\r\n"
    b"/// P0-1 \xe6\x95\x99\xe5\xad\xa6\xe7\xba\xbf\xef\xbc\x9a\xe4\xbb\x8e\xe6\x9c\x80\xe6\x96\xb0\xe8\xae\xad\xe7\xbb\x83\xe7\xbb\x93\xe6\x9e\x9c\xe8\xa1\x8c\xe5\x88\xa4\xe5\xae\x9a\xe6\x8e\x8c\xe6\x8f\xa1\xe8\xaf\x81\xe6\x8d\xae\xe6\x98\xaf\xe5\x90\xa6\xe5\x85\x85\xe5\x88\x86\xe3\x80\x82\r\n"
    b"///\r\n"
    b"/// \xe6\x97\xa0\xe8\x87\xaa\xe8\xaf\x84\xef\xbc\x88\xe4\xb8\x89\xe5\x88\x97\xe7\x9a\x86\xe7\xa9\xba\xef\xbc\x89\xe2\x86\x92 true\xef\xbc\x88\xe6\xb8\x90\xe8\xbf\x9b\xe6\x94\xbe\xe8\xa1\x8c + R-009\xef\xbc\x89\xef\xbc\x9b\r\n"
    b"/// \xe6\x9c\x89\xe8\x87\xaa\xe8\xaf\x84 \xe2\x86\x92 mastery_evidence \xe4\xb8\x89\xe7\xbb\xb4\xe9\x97\xa8\xe6\x8e\xa7\xef\xbc\x88\xe8\xa7\xa3\xe9\x87\x8a\xe2\x89\xa52 / \xe4\xbf\xa1\xe5\xbf\x83\xe2\x89\xa53 / \xe8\xbf\x91\xe8\xbf\x81\xe7\xa7\xbb\xe2\x89\xa51\xef\xbc\x89\xe3\x80\x82\r\n"
    b"bool masteryEvidenceSatisfiedFromRow(TrainingResultRow row) {\r\n"
    b"  final hasExplanation = row.explanationText?.trim().isNotEmpty ?? false;\r\n"
    b"  final hasTransfer = row.transferText?.trim().isNotEmpty ?? false;\r\n"
    b"  if (row.confidenceRating == null && !hasExplanation && !hasTransfer) {\r\n"
    b"    return true;\r\n"
    b"  }\r\n"
    b"  final evidence = MasteryEvidence(\r\n"
    b"    explanation: ExplanationEvidence(\r\n"
    b"      validCount: countExplanationItems(row.explanationText),\r\n"
    b"    ),\r\n"
    b"    confidence: ConfidenceEvidence(\r\n"
    b"      rating: row.confidenceRating ?? 0,\r\n"
    b"    ),\r\n"
    b"    nearTransfer: NearTransferEvidence(\r\n"
    b"      scenarioCount: hasTransfer ? 1 : 0,\r\n"
    b"    ),\r\n"
    b"  );\r\n"
    b"  return evaluateMasteryEvidence(evidence).passed;\r\n"
    b"}\r\n"
    b"\r\n"
    b"/// \xe8\xa7\xa3\xe9\x87\x8a\xe6\x96\x87\xe6\x9c\xac\xe7\x9a\x84\xe6\x9c\x89\xe6\x95\x88\xe6\x9d\xa1\xe7\x9b\xae\xe8\xae\xa1\xe6\x95\xb0\xef\xbc\x9a\xe6\x8c\x89\xe4\xb8\xad\xe6\x96\x87\xe5\x8f\xa5\xe5\x8f\xb7\xe6\x97\x8f/\xe6\x8d\xa2\xe8\xa1\x8c/\xe5\x88\x86\xe5\x8f\xb7\xe5\x88\x87\xe5\x88\x86\xef\xbc\x8c\xe7\xa9\xba\xe6\xae\xb5\xe4\xb8\x8d\xe8\xae\xa1\xe3\x80\x82\r\n"
    b"int countExplanationItems(String? text) {\r\n"
    b"  if (text == null) return 0;\r\n"
    b"  final trimmed = text.trim();\r\n"
    b"  if (trimmed.isEmpty) return 0;\r\n"
    b"  return trimmed\r\n"
    b"      .split(RegExp(r'[\xe3\x80\x82\xef\xbc\x81\xef\xbc\x9f\xef\xbc\x9b\\n;!?]'))\r\n"
    b"      .where((s) => s.trim().isNotEmpty)\r\n"
    b"      .length;\r\n"
    b"}\r\n"
)
if data.count(A3) != 1:
    print("FAIL tail"); sys.exit(1)
data = data.replace(A3, N3)

open(p, "wb").write(data)
print("OK top-level functions")
