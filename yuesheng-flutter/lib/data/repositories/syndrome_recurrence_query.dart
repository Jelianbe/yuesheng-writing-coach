// ─────────────────────────────────────────────────────────────
// syndrome_recurrence_query — 同类症候复发聚合（跨会话，共享查询）
//
// E-1（复诊闭环显性化）：本文件由 growth_service 抽出，使
//   - GrowthService（成长详情页「同类症候复发率」）
//   - DiagnosisRepository（评估链路「复诊」叙事）
// 共用同一聚合实现，避免同一语义出现双实现。
//
// T-20261222-01 降层：DTO [SyndromeRecurrence] 迁 types/，
// 跨会话聚合查询与严重度对比文案随本文件落 data/repositories/。
//
// 语义（延续批次65 B62h，对齐 V1.0 原则4 / V1.1 建议6）：
//   数据源 active_problem：UNIQUE(session_id, syndrome_id) 保证同一会话内
//   同症候仅一条，跨会话多条构成「出现」序列。否定诊断（rejected）不参与。
//   按 created_at 时间序判定「再犯」：某条记录之前存在一条已好转（resolved）
//   记录，则该次出现计为一次复发。复发率 = 再犯 / max(出现-1, 1)。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Variable;

import '../database/database.dart';
import '../../types/syndrome_recurrence.dart';

/// 跨会话聚合同类症候复发率（**低层原语**）。
///
/// [sessionIds] 为 null 时按单一序列聚合全库（旧全库口径，T-20270102-01 起
/// **不再作为全局默认**）；给定集合时把范围收敛到该批会话。
/// 全库默认入口请走 [querySyndromeRecurrencesByWork]（作品级隔离）。
///
/// 排序：复发率降序，同率按出现次数降序（高频问题优先）。
/// 无数据时返回空列表。
Future<List<SyndromeRecurrence>> querySyndromeRecurrences(
  AppDatabase db, {
  Set<String>? sessionIds,
}) async {
  // 空集短路：避免生成 `IN ()`（SQLite 语法错误）。
  if (sessionIds != null && sessionIds.isEmpty) return const [];
  // 绑定变量个数 = 传入的会话数（SQLite 默认上限 999）。单作品的会话数
  // 受章节数制约，远低于该上限，故不做分批。
  final scopeFilter = sessionIds == null
      ? ''
      : 'AND session_id IN (${List.filled(sessionIds.length, '?').join(',')}) ';
  final rows = await (db.customSelect(
    'SELECT syndrome_id, syndrome_name, severity, status, created_at '
    "FROM active_problem WHERE confirmation_status != 'rejected' "
    "AND removed_at IS NULL "
    '$scopeFilter'
    'ORDER BY syndrome_id ASC, created_at ASC',
    variables: sessionIds == null
        ? const []
        : sessionIds.map((id) => Variable.withString(id)).toList(),
  )).get();

  // 按 syndrome_id 分组；行序已由 SQL 保证 created_at 升序，
  // 组内追加即得时间序（与抽出前逐字一致）。
  final groups =
      <String, List<({String name, String severity, String status})>>{};
  for (final row in rows) {
    final id = row.read<String>('syndrome_id');
    groups.putIfAbsent(id, () => []).add((
      name: row.read<String>('syndrome_name'),
      severity: row.read<String>('severity'),
      status: row.read<String>('status'),
    ));
  }

  final result = groups.entries
      .map((e) => _buildRecurrence(e.key, e.value))
      .toList();

  result.sort((a, b) {
    final byRate = b.rate.compareTo(a.rate);
    if (byRate != 0) return byRate;
    return b.occurrences.compareTo(a.occurrences);
  });
  return result;
}

/// 统计单个症候的出现 / 好转 / 复发次数并算复发率。
SyndromeRecurrence _buildRecurrence(
  String syndromeId,
  List<({String name, String severity, String status})> records,
) {
  var recovered = 0;
  var recurrences = 0;
  var wasResolved = false;
  for (final rec in records) {
    // 之前一条已好转 → 本次出现计为复发（V1.0 原则4：同症候反复）。
    // C116-B3：须当前条本身非 resolved 才算「再活跃」——连续两条 resolved
    // 之间没有再活跃，不得误计复发。直接读 rec.status（勿依赖下方才计算的 isResolved）。
    if (wasResolved && rec.status != 'resolved') recurrences++;
    final isResolved = rec.status == 'resolved';
    if (isResolved) recovered++;
    wasResolved = isResolved;
  }
  final occurrences = records.length;
  return SyndromeRecurrence(
    syndromeId: syndromeId,
    syndromeName: records.first.name,
    occurrences: occurrences,
    recovered: recovered,
    recurrences: recurrences,
    rate: occurrences <= 1 ? 0 : recurrences / (occurrences - 1),
    // 末条为「本次」，倒数第二条即「上一次出现」；仅一次时不设基准
    previousSeverity: occurrences >= 2
        ? records[records.length - 2].severity
        : null,
    currentSeverity: records.last.severity,
  );
}

/// 复诊严重度对比叙事（E-1）。
///
/// 评估面板与成长页共用，消除两处口径差（P0-3）。
/// 揪辞原则：只陈述事实对比，不给结论式指令。
String recurrenceSeverityText({
  String? previousSeverity,
  String? currentSeverity,
}) {
  if (previousSeverity == null || currentSeverity == null) return '';
  if (previousSeverity == currentSeverity) {
    return '与上次同为 $currentSeverity';
  }
  return '较上次 $previousSeverity → $currentSeverity';
}
