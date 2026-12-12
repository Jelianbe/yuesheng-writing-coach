// ─────────────────────────────────────────────────────────────
// message_injector_review — FSRS 复习调度注入支（C1-5 第 3 批下沉）
//
// 从 message_injector.dart 逐字位移：活跃症候复习间隔判定（到期 / 临期）、
// 训练记录过滤、末尾连续通过次数（本地自然日去重）、有效通过次数折算与
// 复习调度段文案。本批只改文件边界：不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/database/utils.dart' show nowSec;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/spaced_repetition.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 复习调度持有者：接收编排器注入的仓储，承载 FSRS 间隔重复段装配。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class ReviewScheduleInjectionSupport {
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;

  ReviewScheduleInjectionSupport({
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
  }) : _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo;

  /// P2-9：症候复习调度注入（FSRS 间隔重复，P3 档）。
  ///
  /// 兑现 P3 prompt 承诺（skills_advanced_outline_p4.dart「P3 复习调度」）：
  /// 为每个活跃症候计算复习间隔，到期/临期者注入优先处理指引。
  /// 无活跃症候或全部 fresh → 不注入（P3 指引：无到期则继续当前循环）。
  Future<void> injectReviewSchedule({
    required String sessionId,
    required TeachingPhase phase,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (phase != TeachingPhase.p3Training) return;
    try {
      final active = await _diagnosisRepo.listActiveProblems(sessionId);
      if (active.isEmpty) return;
      final history = await _studentModelRepo.getTeachingHistory(sessionId);
      final now = nowSec();
      final scheduled = _classifyReviewSchedule(
        active: active,
        history: history,
        now: now,
      );
      if (scheduled.due.isEmpty && scheduled.upcoming.isEmpty) return;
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
      // 批1·N2：有效通过次数（含用户回忆难度自评折算；无自评 = 原值，
      // 与改造前逐字节相同）。间隔与到期状态**共用同一个有效次数** ——
      // 否则会出现「间隔 8 天」与「已到期」并存的自相矛盾。
      final effectivePasses = _effectivePasses(recs);
      final lastTs = (recs.last['timestamp'] as num?)?.toInt() ?? now;
      final daysSince = ((now - lastTs) / 86400).floor();
      final label =
          '${p.syndromeId} ${p.syndromeName}（距上次训练 $daysSince 天，间隔 ${fsrsIntervalDaysFor(effectivePasses)} 天）';
      final status = reviewStatusFor(effectivePasses, daysSince);
      if (status == ReviewStatus.due) {
        due.add(label);
      } else if (status == ReviewStatus.upcoming) {
        upcoming.add(label);
      }
    }
    return (due: due, upcoming: upcoming);
  }

  /// P2-9 helper：过滤指定症候的训练记录（按时间 ASC）。
  ///
  /// ★ 单轨ID（2026-10-05）：直比`syndromeId`，不再过归一函数。
  List<Map<String, dynamic>> _syndromeTrainingRecords(
    List<Map<String, dynamic>> history,
    String syndromeId,
  ) {
    return history
        .where(
          (r) =>
              r['type'] == 'training' &&
              r['syndromeId'] is String &&
              r['syndromeId'] == syndromeId,
        )
        .toList()
      ..sort((a, b) {
        final ta = (a['timestamp'] as num?)?.toInt() ?? 0;
        final tb = (b['timestamp'] as num?)?.toInt() ?? 0;
        return ta.compareTo(tb);
      });
  }

  /// P2-9 helper：末尾连续通过次数（B2：按本地自然日去重）。
  ///
  /// 间隔阶梯（1/2/4/8/14 天）以「跨天回忆」为单位推进：同一自然日内的
  /// 多次 passed 只记 1 次步进，防止一天内连刷把阶梯一日拉满到 14 天。
  /// 遇到第一条非 passed 即断链（失败重置语义不变）。
  int _countTrailingPasses(List<Map<String, dynamic>> recs) {
    var passes = 0;
    int? lastDay;
    for (final r in recs.reversed) {
      if (r['result'] != 'passed') break;
      final ts = (r['timestamp'] as num?)?.toInt() ?? 0;
      final day = _localDayKey(ts);
      if (day == lastDay) continue; // 同一自然日的重复通过不累计步进
      lastDay = day;
      passes++;
    }
    return passes;
  }

  /// B2 helper：unix 秒 → 本地自然日键（yyyyMMdd），用于同日去重。
  int _localDayKey(int tsSec) {
    final d = DateTime.fromMillisecondsSinceEpoch(tsSec * 1000);
    return d.year * 10000 + d.month * 100 + d.day;
  }

  /// 批1·N2 helper：**有效**连续通过次数（含用户回忆难度自评折算）。
  ///
  /// - 无自评（旧数据 / 学员跳过 / 值无法解析）⇒ **原值返回**，与改造前逐字节相同
  /// - 有自评 ⇒ `effectivePassesFor` 折算（again 归零 / hard −1 / good 0 / easy +1）
  int _effectivePasses(List<Map<String, dynamic>> recs) {
    if (recs.isEmpty) return 0;
    final passes = _countTrailingPasses(recs);
    final rating = FsrsRating.fromValue(recs.last['userRating'] as String?);
    return rating == null ? passes : effectivePassesFor(passes, rating);
  }

  /// P2-9 helper：复习调度段文案。
  String _buildReviewScheduleSection(
    ({List<String> due, List<String> upcoming}) scheduled,
  ) {
    final sb = StringBuffer('### 症候复习调度（FSRS 间隔重复）\n\n');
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
  }
}
