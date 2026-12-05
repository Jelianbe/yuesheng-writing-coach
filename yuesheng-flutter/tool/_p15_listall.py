# -*- coding: utf-8 -*-
"""P1-5：AppStateRepository 加 listAllEvaluationReports（LF/CRLF 自适应）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\data\repositories\app_state_repository.dart"
data = open(p, "rb").read()
NL = b"\r\n" if b"\r\n" in data else b"\n"
text = data.decode("utf-8")

A = (
    "    return result;\n"
    "  }\n\n"
    "  /// 删除单条评估报告\n"
)
N = (
    "    return result;\n"
    "  }\n\n"
    "  /// P1-5：读取全部会话的全部评估报告（跨会话，按 generatedAt 升序）。\n"
    "  /// 能力进步曲线数据源——评估报告已按轮次落库，此处只做跨会话聚合。\n"
    "  Future<List<EvaluationData>> listAllEvaluationReports() async {\n"
    "    final rows = await (_db.select(\n"
    "      _db.appStates,\n"
    "    )..where((t) => t.key.like('eval_report:%'))).get();\n"
    "    final result = <EvaluationData>[];\n"
    "    for (final row in rows) {\n"
    "      final data = EvaluationData.fromJsonString(row.value);\n"
    "      if (data != null) result.add(data);\n"
    "    }\n"
    "    result.sort((a, b) => a.generatedAt.compareTo(b.generatedAt));\n"
    "    return result;\n"
    "  }\n\n"
    "  /// 删除单条评估报告\n"
)
if text.count(A) != 1:
    A = A.replace("\n", "\r\n")
    N = N.replace("\n", "\r\n")
    if text.count(A) != 1:
        print("FAIL anchor"); sys.exit(1)
text = text.replace(A, N)
open(p, "wb").write(text.encode("utf-8"))
print("OK listAllEvaluationReports")
