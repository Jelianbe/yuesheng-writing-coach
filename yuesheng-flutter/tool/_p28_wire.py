# -*- coding: utf-8 -*-
"""P2-8：isOutlineContext 接线（chat_service 三处 + typedef）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"
d = open(p, encoding="utf-8").read()

# 1. _LoadedContext typedef 加字段
A1 = (
    "  TeachingPhase effectivePhase,\n"
    "  List<ActiveProblemView> activeProblems,\n"
    "});"
)
N1 = (
    "  TeachingPhase effectivePhase,\n"
    "  List<ActiveProblemView> activeProblems,\n"
    "  /// P2-8：大纲语境（会话引用含 outline 角色文件）——驱动 L2 outline 组加载\n"
    "  bool isOutlineContext,\n"
    "});"
)
assert d.count(A1) == 1, d.count(A1)
d = d.replace(A1, N1)

# 2. _loadSessionContext 步骤 4 后加步骤 5 大纲判定
A2 = (
    "    // 4. 加载活跃症候\n"
    "    final activeProblems = await _diagnosisRepo.listActiveProblems(sessionId);\n"
    "    debugPrint('[ChatService] 步骤4: 活跃症候 ${activeProblems.length} 个');\n"
    "    return (\n"
    "      history: history,\n"
    "      userMessageId: userMessageId,\n"
    "      currentSubphase: currentSubphase,\n"
    "      isBeginner: isBeginner,\n"
    "      beginnerLevel: beginnerLevel,\n"
    "      effectivePhase: effectivePhase,\n"
    "      activeProblems: activeProblems,\n"
    "    );\n"
    "  }"
)
N2 = (
    "    // 4. 加载活跃症候\n"
    "    final activeProblems = await _diagnosisRepo.listActiveProblems(sessionId);\n"
    "    debugPrint('[ChatService] 步骤4: 活跃症候 ${activeProblems.length} 个');\n\n"
    "    // 5. P2-8：大纲语境判定——会话引用含 outline 角色附属文件（用户 @ 大纲文件）\n"
    "    final isOutlineContext = await _hasOutlineReference(sessionId);\n"
    "    debugPrint('[ChatService] 步骤5: 大纲语境=$isOutlineContext');\n"
    "    return (\n"
    "      history: history,\n"
    "      userMessageId: userMessageId,\n"
    "      currentSubphase: currentSubphase,\n"
    "      isBeginner: isBeginner,\n"
    "      beginnerLevel: beginnerLevel,\n"
    "      effectivePhase: effectivePhase,\n"
    "      activeProblems: activeProblems,\n"
    "      isOutlineContext: isOutlineContext,\n"
    "    );\n"
    "  }"
)
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)

# 3. _buildSystemPrompt 加参数
A3 = (
    "  List<ChatMessage> _buildSystemPrompt(\n"
    "    TeachingPhase phase,\n"
    "    AttitudeLevel attitude,\n"
    "    TeachingSubphase? subphase,\n"
    "    bool isBeginner, {\n"
    "    required String sessionId,\n"
    "  }) {\n"
    "    final skillCtx = SkillLoadContext(\n"
    "      phase: phase,\n"
    "      attitude: attitude,\n"
    "      subphase: subphase,\n"
    "      isBeginner: isBeginner,\n"
    "    );"
)
N3 = (
    "  List<ChatMessage> _buildSystemPrompt(\n"
    "    TeachingPhase phase,\n"
    "    AttitudeLevel attitude,\n"
    "    TeachingSubphase? subphase,\n"
    "    bool isBeginner, {\n"
    "    required String sessionId,\n"
    "    bool isOutlineContext = false,\n"
    "  }) {\n"
    "    final skillCtx = SkillLoadContext(\n"
    "      phase: phase,\n"
    "      attitude: attitude,\n"
    "      subphase: subphase,\n"
    "      isBeginner: isBeginner,\n"
    "      isOutlineContext: isOutlineContext,\n"
    "    );"
)
assert d.count(A3) == 1, d.count(A3)
d = d.replace(A3, N3)

# 4. _assembleMessagesAndInject 调用 _buildSystemPrompt 传参
A4 = (
    "    final messages = _buildSystemPrompt(\n"
    "      loaded.effectivePhase,\n"
    "      options.attitude,\n"
    "      loaded.currentSubphase,\n"
    "      loaded.isBeginner,\n"
    "      sessionId: sessionId,\n"
    "    );"
)
N4 = (
    "    final messages = _buildSystemPrompt(\n"
    "      loaded.effectivePhase,\n"
    "      options.attitude,\n"
    "      loaded.currentSubphase,\n"
    "      loaded.isBeginner,\n"
    "      sessionId: sessionId,\n"
    "      isOutlineContext: loaded.isOutlineContext,\n"
    "    );"
)
assert d.count(A4) == 1, d.count(A4)
d = d.replace(A4, N4)

# 5. 新增 _hasOutlineReference helper（追加到 _loadSessionContext 之后，类内）
A5 = "    );\n  }\n\n  /// 拼接 system prompt（L1 + L2，R-019 拆出）。"
N5 = (
    "    );\n  }\n\n"
    "  /// P2-8：大纲语境判定——会话引用中存在 fileRole=='outline' 的附属文件。\n"
    "  /// 引用解析失败 / 无 file 引用 → false（降级安全：不触发大纲语境即维持原行为）。\n"
    "  Future<bool> _hasOutlineReference(String sessionId) async {\n"
    "    try {\n"
    "      final refs = await _referenceRepo.listReferences(sessionId);\n"
    "      final fileRefs = refs.where((r) => r.refType == 'file').toList();\n"
    "      if (fileRefs.isEmpty) return false;\n"
    "      final files = await _referenceRepo.getAttachedFilesByIds(\n"
    "        fileRefs.map((r) => r.refId).toList(),\n"
    "      );\n"
    "      return files.any((f) => f.fileRole == 'outline');\n"
    "    } catch (_) {\n"
    "      // R-028 边界：引用查询失败不阻断发送，按非大纲语境降级\n"
    "      return false;\n"
    "    }\n"
    "  }\n\n"
    "  /// 拼接 system prompt（L1 + L2，R-019 拆出）。"
)
assert d.count(A5) == 1, d.count(A5)
d = d.replace(A5, N5)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK P2-8 wire")
