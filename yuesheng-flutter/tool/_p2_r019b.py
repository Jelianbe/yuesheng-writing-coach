# -*- coding: utf-8 -*-
"""P2 收尾：追加 _writeUserMessage helper（修正锚点版）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"
d = open(p, encoding="utf-8").read()

helper = (
    "\n"
    "  /// P2 收尾：写用户消息（会话存在性校验 + 落库 + 快照）。R-019 拆出。\n"
    "  ///\n"
    "  /// D2：会话可能已被删除/清库，UI 持有的过期 ID 直接 INSERT 会外键约束失败\n"
    "  /// 且报错不可读 → 落库前显式校验，明确抛错走 onError。\n"
    "  Future<String> _writeUserMessage(\n"
    "    String sessionId,\n"
    "    String content,\n"
    "    SendMessageOptions options,\n"
    "  ) async {\n"
    "    if (!await _sessionRepo.sessionExists(sessionId)) {\n"
    "      throw Exception('会话不存在或已被删除，请重新打开教练面板');\n"
    "    }\n"
    "    final id = await _sessionRepo.addMessage(\n"
    "      sessionId,\n"
    "      'user',\n"
    "      content,\n"
    "      referencesJson: options.referencesJson,\n"
    "    );\n"
    "    debugPrint('[ChatService] 步骤1: user 消息已写入 id=$id');\n"
    "    return id;\n"
    "  }\n"
    "\n"
    "  /// P2-8：大纲语境判定"
)
A = "  /// P2-8：大纲语境判定"
assert d.count(A) == 1, d.count(A)
d = d.replace(A, helper, 1)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK helper")
