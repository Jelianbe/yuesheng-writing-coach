# -*- coding: utf-8 -*-
"""P2-9 收尾：injectReviewSchedule 拆到 <=50 行（R-019 硬上限）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\message_injector.dart"
d = open(p, encoding="utf-8").read()

head = """    if (phase != TeachingPhase.p3Training) return;
    try {
      final active = await _diagnosisRepo.listActiveProblems(sessionId);
      if (active.isEmpty) return;
      final history = await _studentModelRepo.getTeachingHistory(sessionId);
      final now = nowSec();
      final due = <String>[];
      final upcoming = <String>[];
"""
tail = """      if (due.isEmpty && upcoming.isEmpty) return;
      final sb = StringBuffer('### 症候复习调度（FSRS 间隔重复）\\n\\n');
      if (due.isNotEmpty) {
        sb.writeln('**到期需复习（本轮优先，至多 2 个）**：');
        for (final l in due.take(2)) {
          sb.writeln('- $l —— 学员可提取性低，容易遗忘，优先安排复习');
        }
      }
      if (upcoming.isNotEmpty) {
        sb.writeln('**即将到期（可预防性巩固）**：');
        for (final l in upcoming.take(3)) {
          sb.writeln('- $l');
        }
      }
      markStage(BudgetStageNames.reviewSchedule);
      messages.add(ChatMessage(role: 'system', content: sb.toString()));
    } catch (_) {
      // R-028 边界：复习调度解析失败不阻断发送（降级为不注入）
    }
  }"""

assert d.count(head) == 1, "head"
assert d.count(tail) == 1, "tail"

# 找 head..tail 之间的循环体
i = d.find(head)
j = d.find(tail, i)
body = d[i + len(head):j]
assert "for (final p in active)" in body

new_inner = """      final scheduled = _classifyReviewSchedule(
        active: active,
        history: history,
        now: now,
      );
"""
new_tail = """      if (scheduled.due.isEmpty && scheduled.upcoming.isEmpty) return;
      markStage(BudgetStageNames.reviewSchedule);
      messages.add(
        ChatMessage(
          role: 'system',
          content: _buildReviewScheduleSection(scheduled),
        ),
      );
    } catch (_) {
      // R-028 边界：复习调度解析失败不阻断发送（降级为不注入）
    }
  }

  /// P2-9 helper：逐症候判定复习状态（R-019 拆出，<=50 行）。
  ({List<String> due, List<String> upcoming}) _classifyReviewSchedule({
    required List<ActiveProblemView> active,
    required List<Map<String, dynamic>> history,
    required int now,
  }) {
    final due = <String>[];
    final upcoming = <String>[];
    for (final p in active) {
      final recs = _syndromeTrainingRecords(history, p.syndromeId);
      if (recs.isEmpty) continue;
      final passes = _countTrailingPasses(recs);
      final lastTs = (recs.last['timestamp'] as num?)?.toInt() ?? now;
      final daysSince = ((now - lastTs) / 86400).floor();
      final label =
          '${p.syndromeId} ${p.syndromeName}（距上次训练 $daysSince 天，间隔 ${fsrsIntervalDaysFor(passes)} 天）';
      final status = reviewStatusFor(passes, daysSince);
      if (status == ReviewStatus.due) {
        due.add(label);
      } else if (status == ReviewStatus.upcoming) {
        upcoming.add(label);
      }
    }
    return (due: due, upcoming: upcoming);
  }

  /// P2-9 helper：过滤指定症候的训练记录（按时间 ASC）。
  List<Map<String, dynamic>> _syndromeTrainingRecords(
    List<Map<String, dynamic>> history,
    String syndromeId,
  ) {
    final target = effectiveSyndromeId(syndromeId);
    return history
        .where(
          (r) =>
              r['type'] == 'training' &&
              r['syndromeId'] is String &&
              effectiveSyndromeId(r['syndromeId'] as String) == target,
        )
        .toList()
      ..sort((a, b) {
        final ta = (a['timestamp'] as num?)?.toInt() ?? 0;
        final tb = (b['timestamp'] as num?)?.toInt() ?? 0;
        return ta.compareTo(tb);
      });
  }

  /// P2-9 helper：末尾连续通过次数。
  int _countTrailingPasses(List<Map<String, dynamic>> recs) {
    var passes = 0;
    for (final r in recs.reversed) {
      if (r['result'] == 'passed') {
        passes++;
      } else {
        break;
      }
    }
    return passes;
  }

  /// P2-9 helper：复习调度段文案。
  String _buildReviewScheduleSection(
    ({List<String> due, List<String> upcoming}) scheduled,
  ) {
    final sb = StringBuffer('### 症候复习调度（FSRS 间隔重复）\\n\\n');
    if (scheduled.due.isNotEmpty) {
      sb.writeln('**到期需复习（本轮优先，至多 2 个）**：');
      for (final l in scheduled.due.take(2)) {
        sb.writeln('- $l —— 学员可提取性低，容易遗忘，优先安排复习');
      }
    }
    if (scheduled.upcoming.isNotEmpty) {
      sb.writeln('**即将到期（可预防性巩固）**：');
      for (final l in scheduled.upcoming.take(3)) {
        sb.writeln('- $l');
      }
    }
    return sb.toString();
  }"""

d = d[:i] + head + new_inner + new_tail + d[j + len(tail):]
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK split")
