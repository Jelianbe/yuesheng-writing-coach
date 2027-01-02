// ─────────────────────────────────────────────────────────────
// syndrome_recurrence_work_scope — 作品级隔离的复发聚合（默认作用域）
//
// T-20270102-01（舰长 2027-01-02 裁定 U1 ①：作品级隔离为默认）。
//
// 为什么要有这一层：`querySyndromeRecurrences` 只看 active_problem 的
// created_at 序列，不知道行属于哪部作品。跨作品混在一个序列里时，
// 「作品 A 已好转 → 作品 B 同症候首次出现」会被静默计成一次复发；
// 对换了题材/开了新书的写作者，这是假信号。
//
// 口径：
//   - 按作品分桶（会话归属复用 collectManuscriptSessionIds 并集语义）；
//   - 桶内聚合仍走 [querySyndromeRecurrences]（单一聚合真源）；
//   - 未归属任何作品的会话合成一个「未归属」桶（自由对话之间仍可复发）；
//   - 跨桶合并：occurrences / recovered / recurrences 直接相加；
//     rate = Σrecurrences / Σmax(occurrences-1, 0)（每部作品第一次出现
//     不构成复发机会）；合并后不给「较上次」严重度对比（避免把别作品的
//     上一次当成同一部作品的上一次）。
// ─────────────────────────────────────────────────────────────

import '../database/database.dart';
import 'manuscript_scope_query.dart';
import 'syndrome_recurrence_query.dart';
import '../../types/syndrome_recurrence.dart';

/// 全库复发聚合的**默认入口**：作品级隔离。
///
/// 替代「直接 `querySyndromeRecurrences(db)` 不传 sessionIds」的全局调用，
/// 使成长页与评估复诊共用同一作用域口径。
Future<List<SyndromeRecurrence>> querySyndromeRecurrencesByWork(
  AppDatabase db,
) async {
  final buckets = await _workBuckets(db);
  final perSyndrome = <String, List<SyndromeRecurrence>>{};
  for (final ids in buckets) {
    final rows = await querySyndromeRecurrences(db, sessionIds: ids);
    for (final r in rows) {
      perSyndrome.putIfAbsent(r.syndromeId, () => []).add(r);
    }
  }
  final merged = perSyndrome.values.map(_mergeBuckets).toList();
  merged.sort(_byRateDesc);
  return merged;
}

/// 把「有 active_problem 的会话」按作品分桶，未归属的合成一桶。
///
/// 先取有问题的会话，再与各作品会话集求交——避免把无关会话塞进 IN 子句
/// （SQLite 绑定变量有上限，且多数作品会话并无活跃问题）。
Future<List<Set<String>>> _workBuckets(AppDatabase db) async {
  final problemSessions = await _problemSessionIds(db);
  if (problemSessions.isEmpty) return const [];
  final buckets = <Set<String>>[];
  final assigned = <String>{};
  final manuscripts = await db.select(db.manuscripts).get();
  for (final m in manuscripts) {
    final ids = await collectManuscriptSessionIds(db, m.id);
    final relevant = ids.intersection(problemSessions).difference(assigned);
    if (relevant.isEmpty) continue;
    assigned.addAll(relevant);
    buckets.add(relevant);
  }
  final orphan = problemSessions.difference(assigned);
  if (orphan.isNotEmpty) buckets.add(orphan);
  return buckets;
}

/// 有有效复发数据源的会话集合（与聚合查询的过滤条件逐字一致）。
Future<Set<String>> _problemSessionIds(AppDatabase db) async {
  final rows = await db
      .customSelect(
        'SELECT DISTINCT session_id FROM active_problem '
        "WHERE confirmation_status != 'rejected' AND removed_at IS NULL",
      )
      .get();
  return rows.map((r) => r.read<String>('session_id')).toSet();
}

/// 合并同一症候在多个作品桶里的统计。
SyndromeRecurrence _mergeBuckets(List<SyndromeRecurrence> parts) {
  if (parts.length == 1) return parts.first;
  var occurrences = 0;
  var recovered = 0;
  var recurrences = 0;
  var opportunities = 0;
  for (final p in parts) {
    occurrences += p.occurrences;
    recovered += p.recovered;
    recurrences += p.recurrences;
    if (p.occurrences > 1) opportunities += p.occurrences - 1;
  }
  return SyndromeRecurrence(
    syndromeId: parts.first.syndromeId,
    syndromeName: parts.first.syndromeName,
    occurrences: occurrences,
    recovered: recovered,
    recurrences: recurrences,
    rate: opportunities == 0 ? 0 : recurrences / opportunities,
    // 跨桶合并后不给「较上次」严重度：上一次属于哪部作品已不确定。
  );
}

int _byRateDesc(SyndromeRecurrence a, SyndromeRecurrence b) {
  final byRate = b.rate.compareTo(a.rate);
  if (byRate != 0) return byRate;
  return b.occurrences.compareTo(a.occurrences);
}
