// T-20261214-01：已移除症候的聚合读取与恢复（从 diagnosis_repository.dart
// 拆出以守 R-019 文件体量；经 export 由 diagnosis_repository.dart 透出）。

import 'package:drift/drift.dart';
import '../../types/syndrome_name_resolver.dart';
import '../database/database.dart';
import '../database/utils.dart';
import 'diagnosis_repository.dart';
import 'repository_write_guard.dart';

extension DiagnosisRestoreOps on DiagnosisRepository {
  /// T-20261214-01：跨会话已移除症候聚合（按 syndrome_id 去重，取最近 removed_at）。
  Future<List<RemovedSyndromeView>> listRemovedSyndromes() async {
    final rows = await (db.select(
      db.activeProblems,
    )..where((t) => t.removedAt.isNotNull())).get();
    final grouped = <String, RemovedSyndromeView>{};
    final sessions = <String, Set<String>>{};
    for (final r in rows) {
      final at = r.removedAt ?? 0;
      final name = resolveSyndromeName(r.syndromeId) ?? r.syndromeName;
      final cur = grouped[r.syndromeId];
      if (cur == null || at > cur.removedAt) {
        grouped[r.syndromeId] = RemovedSyndromeView(
          syndromeId: r.syndromeId,
          syndromeName: name,
          removedAt: at,
          sessionCount: 0,
        );
      }
      sessions.putIfAbsent(r.syndromeId, () => <String>{}).add(r.sessionId);
    }
    final list =
        grouped.values
            .map(
              (v) => RemovedSyndromeView(
                syndromeId: v.syndromeId,
                syndromeName: v.syndromeName,
                removedAt: v.removedAt,
                sessionCount: sessions[v.syndromeId]!.length,
              ),
            )
            .toList()
          ..sort((a, b) => b.removedAt.compareTo(a.removedAt));
    return list;
  }

  /// T-20261214-01：恢复单会话内某症候（removed_at 置 NULL + 重算 summary）。
  Future<int> restoreProblem(String sessionId, String syndromeId) =>
      guardRepoWrite('diagnosis', 'restoreProblem', () async {
        final n =
            await (db.update(db.activeProblems)..where(
                  (t) =>
                      t.sessionId.equals(sessionId) &
                      t.syndromeId.equals(syndromeId) &
                      t.removedAt.isNotNull(),
                ))
                .write(
                  ActiveProblemsCompanion(
                    removedAt: const Value(null),
                    updatedAt: Value(nowSec()),
                  ),
                );
        if (n > 0) await refreshDiagnosisSummary(sessionId);
        return n;
      });

  /// T-20261214-01：按症候恢复（跨会话全部已移除行），重算受影响会话 summary。
  Future<int> restoreSyndrome(String syndromeId) =>
      guardRepoWrite('diagnosis', 'restoreSyndrome', () async {
        final rows =
            await (db.select(db.activeProblems)..where(
                  (t) =>
                      t.syndromeId.equals(syndromeId) & t.removedAt.isNotNull(),
                ))
                .get();
        if (rows.isEmpty) return 0;
        final sessionIds = rows.map((r) => r.sessionId).toSet();
        await (db.update(db.activeProblems)..where(
              (t) => t.syndromeId.equals(syndromeId) & t.removedAt.isNotNull(),
            ))
            .write(
              ActiveProblemsCompanion(
                removedAt: const Value(null),
                updatedAt: Value(nowSec()),
              ),
            );
        for (final sid in sessionIds) {
          await refreshDiagnosisSummary(sid);
        }
        return rows.length;
      });
}
