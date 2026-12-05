# -*- coding: utf-8 -*-
"""P2-9：message_injector 注入「症候复习调度」段 + 预算表条目 + chat_service 接线。"""
import sys

MI = r"D:\ai-teacher\yuesheng-flutter\lib\services\message_injector.dart"
BT = r"D:\ai-teacher\yuesheng-flutter\lib\config\token_budget_table.dart"
CS = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"

# ── 1. message_injector：import + 方法 ──────────────────────
d = open(MI, encoding="utf-8").read()

A0 = "import 'package:writingcoach/services/syndrome_skill_levels.dart';"
N0 = (
    "import 'package:writingcoach/services/spaced_repetition.dart';\n"
    "import 'package:writingcoach/services/syndrome_registry.dart'\n"
    "    show effectiveSyndromeId;\n"
    "import 'package:writingcoach/services/syndrome_skill_levels.dart';"
)
assert d.count(A0) == 1, d.count(A0)
d = d.replace(A0, N0)

# 方法插在 injectDiagnosisLock 定义之前
A1 = "  /// 5.2.4 Focus 锁定：命中训练目标时注入训练锁"
N1 = (
    "  /// P2-9：症候复习调度注入（FSRS 间隔重复，P3 档）。\n"
    "  ///\n"
    "  /// 兑现 P3 prompt 承诺（skills_advanced_outline_p4.dart「P3 复习调度」）：\n"
    "  /// 为每个活跃症候计算复习间隔，到期/临期者注入优先处理指引。\n"
    "  /// 无活跃症候或全部 fresh → 不注入（P3 指引：无到期则继续当前循环）。\n"
    "  Future<void> injectReviewSchedule({\n"
    "    required String sessionId,\n"
    "    required TeachingPhase phase,\n"
    "    required List<ChatMessage> messages,\n"
    "    required void Function(String) markStage,\n"
    "  }) async {\n"
    "    if (phase != TeachingPhase.p3Training) return;\n"
    "    try {\n"
    "      final active = await _diagnosisRepo.listActiveProblems(sessionId);\n"
    "      if (active.isEmpty) return;\n"
    "      final history = await _studentModelRepo.getTeachingHistory(sessionId);\n"
    "      final now = nowSec();\n"
    "      final due = <String>[];\n"
    "      final upcoming = <String>[];\n"
    "      for (final p in active) {\n"
    "        final recs = history\n"
    "            .where(\n"
    "              (r) =>\n"
    "                  r['type'] == 'training' &&\n"
    "                  r['syndromeId'] is String &&\n"
    "                  effectiveSyndromeId(r['syndromeId'] as String) ==\n"
    "                      effectiveSyndromeId(p.syndromeId),\n"
    "            )\n"
    "            .toList()\n"
    "          ..sort((a, b) {\n"
    "            final ta = (a['timestamp'] as num?)?.toInt() ?? 0;\n"
    "            final tb = (b['timestamp'] as num?)?.toInt() ?? 0;\n"
    "            return ta.compareTo(tb);\n"
    "          });\n"
    "        if (recs.isEmpty) continue;\n"
    "        var passes = 0;\n"
    "        for (final r in recs.reversed) {\n"
    "          if (r['result'] == 'passed') {\n"
    "            passes++;\n"
    "          } else {\n"
    "            break;\n"
    "          }\n"
    "        }\n"
    "        final lastTs = (recs.last['timestamp'] as num?)?.toInt() ?? now;\n"
    "        final daysSince = ((now - lastTs) / 86400).floor();\n"
    "        final status = reviewStatusFor(passes, daysSince);\n"
    "        final label =\n"
    "            '${p.syndromeId} ${p.syndromeName}（距上次训练 $daysSince 天，"
    "间隔 ${fsrsIntervalDaysFor(passes)} 天）';\n"
    "        if (status == ReviewStatus.due) {\n"
    "          due.add(label);\n"
    "        } else if (status == ReviewStatus.upcoming) {\n"
    "          upcoming.add(label);\n"
    "        }\n"
    "      }\n"
    "      if (due.isEmpty && upcoming.isEmpty) return;\n"
    "      final sb = StringBuffer('### 症候复习调度（FSRS 间隔重复）\\n\\n');\n"
    "      if (due.isNotEmpty) {\n"
    "        sb.writeln('**到期需复习（本轮优先，至多 2 个）**：');\n"
    "        for (final l in due.take(2)) {\n"
    "          sb.writeln('- $l —— 学员可提取性低，容易遗忘，优先安排复习');\n"
    "        }\n"
    "      }\n"
    "      if (upcoming.isNotEmpty) {\n"
    "        sb.writeln('**即将到期（可预防性巩固）**：');\n"
    "        for (final l in upcoming.take(3)) {\n"
    "          sb.writeln('- $l');\n"
    "        }\n"
    "      }\n"
    "      markStage(BudgetStageNames.reviewSchedule);\n"
    "      messages.add(ChatMessage(role: 'system', content: sb.toString()));\n"
    "    } catch (_) {\n"
    "      // R-028 边界：复习调度解析失败不阻断发送（降级为不注入）\n"
    "    }\n"
    "  }\n\n"
    "  /// 5.2.4 Focus 锁定：命中训练目标时注入训练锁"
)
assert d.count(A1) == 1, d.count(A1)
d = d.replace(A1, N1)
open(MI, "w", encoding="utf-8", newline="\n").write(d)
print("OK injector method")

# ── 2. 预算表条目 ──────────────────────────────────────────
d = open(BT, encoding="utf-8").read()
A2 = "  static const String skillLevel = '学员技能层级软引导';"
N2 = "  static const String skillLevel = '学员技能层级软引导';\n  static const String reviewSchedule = '症候复习调度（FSRS）';"
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)
A3 = (
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.outputConstraints,"
)
N3 = (
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.reviewSchedule,\n"
    "      worstCaseTokens: 500, // P2-9：FSRS 调度段（≤2 到期 + ≤3 临期）\n"
    "      degradePriority: 3,\n"
    "    ),\n"
    "    TokenBudgetStage(\n"
    "      name: BudgetStageNames.outputConstraints,"
)
assert d.count(A3) == 1, d.count(A3)
d = d.replace(A3, N3)
open(BT, "w", encoding="utf-8", newline="\n").write(d)
print("OK budget table")

# ── 3. chat_service：_injectContext 加 phase 参数 + 调用 ────
d = open(CS, encoding="utf-8").read()
A4 = (
    "  Future<_InjectedContext> _injectContext({\n"
    "    required String sessionId,\n"
    "    required String content,\n"
    "    required List<ChatMessage> messages,\n"
    "    required void Function(String) markStage,\n"
    "    required List<ActiveProblemView> activeProblems,\n"
    "    required TeachingSubphase? currentSubphase,\n"
    "    required BeginnerLevel? beginnerLevel,\n"
    "  }) async {"
)
N4 = (
    "  Future<_InjectedContext> _injectContext({\n"
    "    required String sessionId,\n"
    "    required String content,\n"
    "    required List<ChatMessage> messages,\n"
    "    required void Function(String) markStage,\n"
    "    required List<ActiveProblemView> activeProblems,\n"
    "    required TeachingSubphase? currentSubphase,\n"
    "    required BeginnerLevel? beginnerLevel,\n"
    "    required TeachingPhase phase,\n"
    "  }) async {"
)
assert d.count(A4) == 1, d.count(A4)
d = d.replace(A4, N4)

A5 = "    await _messageInjector.injectDiagnosisLock("
N5 = (
    "    // P2-9：FSRS 复习调度（P3 档，activeProblems 数据与注入同源）\n"
    "    await _messageInjector.injectReviewSchedule(\n"
    "      sessionId: sessionId,\n"
    "      phase: phase,\n"
    "      messages: messages,\n"
    "      markStage: markStage,\n"
    "    );\n"
    "    await _messageInjector.injectDiagnosisLock("
)
assert d.count(A5) == 1, d.count(A5)
d = d.replace(A5, N5)

A6 = (
    "      activeProblems: loaded.activeProblems,\n"
    "      currentSubphase: loaded.currentSubphase,\n"
    "      beginnerLevel: loaded.beginnerLevel,\n"
    "    );\n"
    "    return ("
)
N6 = (
    "      activeProblems: loaded.activeProblems,\n"
    "      currentSubphase: loaded.currentSubphase,\n"
    "      beginnerLevel: loaded.beginnerLevel,\n"
    "      phase: loaded.effectivePhase,\n"
    "    );\n"
    "    return ("
)
assert d.count(A6) == 1, d.count(A6)
d = d.replace(A6, N6)
open(CS, "w", encoding="utf-8", newline="\n").write(d)
print("OK chat_service")
