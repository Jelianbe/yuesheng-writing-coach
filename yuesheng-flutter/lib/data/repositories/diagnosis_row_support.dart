// DiagnosisRowSupport — diagnosis 行级 JSON 编解码 + 提交辅助顶层函数
// （T-20261215-04 批 2 真分解，自 `diagnosis_repository.dart` 逐字搬出）
//
// 搬出内容（全部改成显式入参、无实例状态）：
//   - `parseSyndromes`（原宿主私有 `_parseSyndromes`）
//   - `parseExcludedList`（原宿主私有 `_parseExcludedList`）
//   - `countSyndromeOccurrences`（原宿主私有 `_countSyndromeOccurrences`，`_db` → 显式 `db`）
//   - `resolvePendingLifecycle`（原宿主私有 `_resolvePendingLifecycle`，`_db` → 显式 `db`）
//
// 为什么独立文件：编解码是「字符串 → 结构」纯函数（唯一副作用是 logDecodeFailure
// 留痕，R-028 边界层）；两个提交辅助是事务内独立 DB 查询 / 裁决 —— 把「事务写」
// 留在 repo，把「事务内辅助」搬为带显式 db 参数的顶层函数（依赖显式化，无隐式 this）。
//
// ⚠️ 本文件不得出现驼峰形式的 excluded 列名字面量
// （excluded_json_grep_guard_test 白名单仅 tables_diagnosis / database.g.dart /
// diagnosis_repository.dart 三文件）；日志字段一律小写下划线 `diagnosis.excluded_json`。
//
// 依赖方向：只 import dart:convert / drift / database.dart / contracts 端口注册表 /
// teaching_types.dart（ParsedExclusion）；**不 import `diagnosis_repository.dart`** ⇒ 无环。
//
// 等价值矩阵：test/data/repositories/t20261216_04_diagnosis_repository_matrix_test.dart。
import 'dart:convert';

import 'package:drift/drift.dart';
import '../../contracts/service_ports_registry.dart';
import '../../types/teaching_types.dart';
import '../database/database.dart';

/// 安全解析 syndromes JSON
/// 复刻 safeParseSyndromes
List<Map<String, dynamic>> parseSyndromes(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded.whereType<Map<String, dynamic>>().toList();
    }
  } catch (e, st) {
    errorCapturePort.recordDecodeFailure(
      field: 'diagnosis.syndromes',
      error: e,
      stack: st,
    );
  }
  return [];
}

/// ★ ADR-0012（v50）：把 diagnosis_results.excluded_json（JSON 文本）解码回
/// [ParsedExclusion] 列表。循 [parseSyndromes] 先例（边界层 try/catch +
/// logDecodeFailure 留痕，R-028）：
///   - null / 空串 ⇒ const []（存量行恒 NULL，读回空不崩）；
///   - 畸形 JSON ⇒ 留痕后退化为 const []（静默降级必留痕）。
List<ParsedExclusion> parseExcludedList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ParsedExclusion.fromJson)
          .toList();
    }
  } catch (e, st) {
    errorCapturePort.recordDecodeFailure(
      field: 'diagnosis.excluded_json',
      error: e,
      stack: st,
    );
  }
  return const [];
}

/// Count prior occurrences of each syndrome_id across sessions (Part B recurrence).
/// （原宿主私有 `_countSyndromeOccurrences`：`_db` → 显式 [db] 入参，SQL 条件原样）
Future<Map<String, int>> countSyndromeOccurrences(
  AppDatabase db,
  List<Map<String, dynamic>> syndromes,
) async {
  final ids = syndromes
      .map((s) => s['syndrome_id'] as String?)
      .whereType<String>()
      .where((id) => id.isNotEmpty)
      .toSet()
      .toList();
  final counts = <String, int>{};
  if (ids.isEmpty) return counts;
  final rows = await (db.select(
    db.activeProblems,
  )..where((t) => t.syndromeId.isIn(ids) & t.removedAt.isNull())).get();
  for (final r in rows) {
    counts[r.syndromeId] = (counts[r.syndromeId] ?? 0) + 1;
  }
  return counts;
}

/// C126 §2.3：新 confirmed 行落库后，裁决同 session 旧 pending 行的终态。
///
/// pending 行症候 id 集合 ⊆ 新 confirmed 行症候 id 集合 → 被正式诊断验证，升级
/// 'confirmed'；否则 → 被后续正式诊断覆盖，置 'replaced'（保留历史，不删）。
/// 仅在非教学轮（新写 confirmed 行）路径调用。
Future<void> resolvePendingLifecycle(
  AppDatabase db,
  String sessionId,
  List<Map<String, dynamic>> confirmedSyndromes,
) async {
  final confirmedIds = confirmedSyndromes
      .map((s) => s['syndrome_id'] as String?)
      .whereType<String>()
      .where((id) => id.isNotEmpty)
      .toSet();

  final pendingRows =
      await (db.select(db.diagnosisResults)..where(
            (t) => t.sessionId.equals(sessionId) & t.status.equals('pending'),
          ))
          .get();

  for (final row in pendingRows) {
    final pendingIds = parseSyndromes(row.syndromes)
        .map((s) => s['syndrome_id'] as String?)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();
    final upgraded = pendingIds.every(confirmedIds.contains);
    await (db.update(
      db.diagnosisResults,
    )..where((t) => t.id.equals(row.id))).write(
      DiagnosisResultsCompanion(
        status: Value(upgraded ? 'confirmed' : 'replaced'),
      ),
    );
  }
}
