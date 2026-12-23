// ─────────────────────────────────────────────────────────────
// ADR-0021 · removed_at 软移除夹具
//
// 覆盖（判据见 `.ai/adr/0021-active_problem软移除-removed_at轻量方案.md` §九）：
//   写侧：removeProblem 行仍在 / status=active / removed_at 非空 / summary 重算
//   8 处读点：已移除行对该读点不可见（逐条独立可点名用例）
//   回归保护：resolved 行 / 正常 active 行 / 已移除行在新过滤下的可见性
//
// 用例点名命令（每条均可单独跑到）：
//   flutter test test/services/removed_at_fixtures_test.dart --plain-name "..."
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matcher/matcher.dart' as matcher;

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/growth_service.dart';
import 'package:writingcoach/services/progress_service.dart';
import 'package:writingcoach/data/repositories/syndrome_recurrence_query.dart';

void main() {
  late AppDatabase db;
  late String sessionId;
  late DiagnosisRepository repo;
  late SessionRepository sessionRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    sessionId = await sessionRepo.createBlankSession();
    repo = DiagnosisRepository(db);
  });

  tearDown(() => db.close());

  Future<void> insertProblem({
    required String syndromeId,
    String? sessionId_,
    String name = '症候',
    String severity = 'L2',
    String status = 'active',
    String? confirmationStatus,
    int? createdAt,
    int? resolvedAt,
    int? removedAt,
  }) async {
    await db
        .into(db.activeProblems)
        .insert(
          ActiveProblemsCompanion.insert(
            id: 'ap-${generateUuid()}',
            sessionId: sessionId_ ?? sessionId,
            syndromeId: syndromeId,
            syndromeName: Value(name),
            severity: Value(severity),
            status: Value(status),
            confirmationStatus: Value(confirmationStatus ?? 'suspected'),
            createdAt: Value(createdAt ?? nowSec()),
            resolvedAt: Value(resolvedAt),
            removedAt: Value(removedAt),
          ),
        );
  }

  Future<Map<String, dynamic>> readSummary(String sid) async {
    final s = await (db.select(
      db.sessions,
    )..where((t) => t.id.equals(sid))).getSingle();
    return jsonDecode(s.diagnosisSummary) as Map<String, dynamic>;
  }

  group('写侧 removeProblem（软移除打标）', () {
    test(
      '行仍在 / status=active / resolved_at 空 / removed_at 非空 / summary 重算',
      () async {
        await repo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sessionId,
            messageId: 'msg-1',
            syndromes: [
              {'syndrome_id': 'S001', 'name': '情节断裂', 'severity': 'L2'},
            ],
            suggestedActions: [],
            confidence: 0.8,
          ),
        );

        final before = await readSummary(sessionId);
        expect(before['total_problems'], 1);

        await repo.removeProblem(sessionId, 'S001');

        final rows = await db.select(db.activeProblems).get();
        expect(rows, hasLength(1));
        final row = rows.single;
        expect(row.status, 'active');
        expect(row.resolvedAt, matcher.isNull);
        expect(row.removedAt, matcher.isNotNull);

        final after = await readSummary(sessionId);
        expect(after['total_problems'], 0, reason: 'summary 已按未移除行重算');
        expect(await repo.listActiveProblems(sessionId), isEmpty);
      },
    );
  });

  group('8 处读点过滤（已移除行不可见）', () {
    test('读点1 _countSyndromeOccurrences：已移除历史行不计入复发次数', () async {
      // 两个额外会话各一条正常 S001（计入出现次数）
      final s1 = await sessionRepo.createBlankSession();
      final s2 = await sessionRepo.createBlankSession();
      await insertProblem(syndromeId: 'S001', sessionId_: s1, name: '情节断裂');
      await insertProblem(syndromeId: 'S001', sessionId_: s2, name: '情节断裂');
      // 两个额外会话各一条已移除 S002（不计入出现次数）
      final s3 = await sessionRepo.createBlankSession();
      final s4 = await sessionRepo.createBlankSession();
      await insertProblem(
        syndromeId: 'S002',
        sessionId_: s3,
        name: '角色单薄',
        removedAt: nowSec(),
      );
      await insertProblem(
        syndromeId: 'S002',
        sessionId_: s4,
        name: '角色单薄',
        removedAt: nowSec(),
      );

      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sessionId,
          messageId: 'm1',
          syndromes: [
            {
              'syndrome_id': 'S001',
              'name': '情节断裂',
              'severity': 'L2',
              'evidence': ['这是一条足够长的具体原文片段'],
            },
            {
              'syndrome_id': 'S002',
              'name': '角色单薄',
              'severity': 'L2',
              'evidence': ['这是一条足够长的具体原文片段'],
            },
          ],
          suggestedActions: [],
          confidence: 0.8,
        ),
      );

      final problems = await repo.listActiveProblems(sessionId);
      final p1 = problems.firstWhere((p) => p.syndromeId == 'S001');
      final p2 = problems.firstWhere((p) => p.syndromeId == 'S002');
      // S001 出现 2 次 → recurrenceOccurrences=3 → 复现加成 +0.15；0.55+0.15=0.70
      expect(p1.evidenceConfidence, closeTo(0.70, 0.01));
      // S002 已移除行不计 → 出现 0 次 → recurrenceOccurrences=1 → 无加成；0.55
      expect(p2.evidenceConfidence, closeTo(0.55, 0.01));
    });

    test('读点2 _updateDiagnosisSummary：已移除行不计入 total_problems', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sessionId,
          messageId: 'm1',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '情节断裂', 'severity': 'L2'},
          ],
          suggestedActions: [],
          confidence: 0.8,
        ),
      );
      final summary = await readSummary(sessionId);
      expect(summary['total_problems'], 1);
    });

    test('读点3 querySyndromeRecurrences：已移除行不进复发序列', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      final rec = await querySyndromeRecurrences(db);
      final ids = rec.map((r) => r.syndromeId).toSet();
      expect(ids, contains('S001'));
      expect(ids, isNot(contains('S002')));
      expect(rec.firstWhere((r) => r.syndromeId == 'S001').occurrences, 1);
    });

    test('读点4 queryDiagnosisStats：已移除行不计入 active/resolved 分流', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      final overview = await GrowthService(db).getGrowthOverview();
      expect(overview.totalActive, 1);
      expect(overview.totalResolved, 0);
    });

    test('读点5 getAbilityScores：已移除行不计入 detected（评分不被拉低）', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '情节断裂',
        removedAt: nowSec(),
      );
      final scores = await GrowthService(db).getAbilityScores();
      final byDim = {for (final s in scores) s.dimension: s};
      // detected=1 / resolved=0 → 80 - 5 = 75（若移除行被计入 detected=2 → 70）
      expect(byDim['情节构建']!.score, 75);
    });

    test('读点6 getSyndromeHistory：已移除行不作为 detected 事件', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      final events = await GrowthService(db).getSyndromeHistory(days: 30);
      final ids = events.map((e) => e.syndromeId).toSet();
      expect(ids, contains('S001'));
      expect(ids, isNot(contains('S002')));
    });

    test(
      '读点7 getProgressSummary：已移除行不进 totalProblems / activeProblems',
      () async {
        await insertProblem(syndromeId: 'S001', name: '情节断裂');
        await insertProblem(
          syndromeId: 'S002',
          name: '角色单薄',
          removedAt: nowSec(),
        );
        final summary = await ProgressService(db).getProgressSummary(sessionId);
        expect(summary.totalProblems, 1);
        expect(summary.activeProblems, 1);
        expect(summary.resolvedProblems, 0);
      },
    );

    test('读点8 getProblemStats：已移除行不进问题统计列表', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      final stats = await ProgressService(db).getProblemStats(sessionId);
      expect(stats.map((s) => s.syndromeId), ['S001']);
    });
  });

  group('回归保护（可见性）', () {
    test('resolved 行：resolvedSyndromeIds 可见、活跃列表不可见', () async {
      await insertProblem(
        syndromeId: 'S003',
        name: '已解决症候',
        status: 'resolved',
        resolvedAt: nowSec(),
      );
      final ids = await repo.resolvedSyndromeIds(sessionId);
      expect(ids, contains('S003'));
      expect(await repo.listActiveProblems(sessionId), isEmpty);
    });

    test('正常 active 行：活跃集合可见', () async {
      await insertProblem(syndromeId: 'S001', name: '情节断裂');
      final problems = await repo.listActiveProblems(sessionId);
      expect(problems.map((p) => p.syndromeId), ['S001']);
    });

    test('已移除行：不复活可见（活跃 / 复发 / 问题统计读点均排除）', () async {
      await insertProblem(
        syndromeId: 'S002',
        name: '角色单薄',
        removedAt: nowSec(),
      );
      expect(await repo.listActiveProblems(sessionId), isEmpty);
      expect(await ProgressService(db).getProblemStats(sessionId), isEmpty);
      expect(await querySyndromeRecurrences(db), isEmpty);
    });
  });
}
