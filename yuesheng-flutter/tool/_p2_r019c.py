# -*- coding: utf-8 -*-
"""P2 收尾：清残留局部变量 + _loadSessionContext 步骤1改调 helper。"""
import sys

MI = r"D:\ai-teacher\yuesheng-flutter\lib\services\message_injector.dart"
CS = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"

d = open(MI, encoding="utf-8").read()
A = (
    "      final history = await _studentModelRepo.getTeachingHistory(sessionId);\n"
    "      final now = nowSec();\n"
    "      final due = <String>[];\n"
    "      final upcoming = <String>[];\n"
    "      final scheduled = _classifyReviewSchedule("
)
N = (
    "      final history = await _studentModelRepo.getTeachingHistory(sessionId);\n"
    "      final now = nowSec();\n"
    "      final scheduled = _classifyReviewSchedule("
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(MI, "w", encoding="utf-8", newline="\n").write(d)
print("OK injector cleanup")

d = open(CS, encoding="utf-8").read()
A = (
    "    // 1. 写入用户消息（批次71：@ 引用快照随 user 消息落库）\n"
    "    // ADR-C84：返回 id 供发送后立即上屏（不等 AI 回复）\n"
    "    // D2：落库前显式校验会话存在性（R-028 边界防御）。会话可能已被删除/清库，\n"
    "    // UI 持有的过期 ID 直接 INSERT 会外键约束失败且报错不可读 → 明确抛错走 onError。\n"
    "    if (!await _sessionRepo.sessionExists(sessionId)) {\n"
    "      throw Exception('会话不存在或已被删除，请重新打开教练面板');\n"
    "    }\n"
    "    final userMessageId = await _sessionRepo.addMessage(\n"
    "      sessionId,\n"
    "      'user',\n"
    "      content,\n"
    "      referencesJson: options.referencesJson,\n"
    "    );\n"
    "    debugPrint('[ChatService] 步骤1: user 消息已写入 id=$userMessageId');\n"
    "\n"
    "    // 2. 获取历史消息（已含 user）"
)
N = (
    "    // 1. 写入用户消息（批次71：@ 引用快照随 user 消息落库；D2 落库前校验会话）\n"
    "    final userMessageId = await _writeUserMessage(\n"
    "      sessionId,\n"
    "      content,\n"
    "      options,\n"
    "    );\n"
    "\n"
    "    // 2. 获取历史消息（已含 user）"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(CS, "w", encoding="utf-8", newline="\n").write(d)
print("OK chat_service step1")
