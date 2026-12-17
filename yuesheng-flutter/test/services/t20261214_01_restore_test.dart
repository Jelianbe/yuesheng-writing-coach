// T-20261214-01 恢复入口：仓储层夹具（按症候跨会话聚合 / 单会话恢复 / 幂等）
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';

void main() {
  late AppDatabase db;
  late DiagnosisRepository repo;
  late SessionRepository sessionRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DiagnosisRepository(db);
    sessionRepo = SessionRepository(db);
  });
  tearDown(() => db.close());

  Future<String> addSession() => sessionRepo.createBlankSession();

  Future<void> insertProblem(String sid, String syndromeId, {int? removedAt}) {
    return db
        .into(db.activeProblems)
        .insert(
          ActiveProblemsCompanion.insert(
            id: 'ap-${generateUuid()}',
            sessionId: sid,
            syndromeId: syndromeId,
            syndromeName: const Value('旧名'),
            severity: const Value('L2'),
            removedAt: Value(removedAt),
            createdAt: Value(nowSec()),
          ),
        );
  }

  test('T-20261214-01 R1 跨会话按症候去重聚合 + 恢复清两行且行数不变', () async {
    final s1 = await addSession();
    final s2 = await addSession();
    await insertProblem(s1, 'P001', removedAt: 100);
    await insertProblem(s2, 'P001', removedAt: 200);
    await insertProblem(s1, 'P002', removedAt: 150);

    final list = await repo.listRemovedSyndromes();
    expect(list.map((e) => e.syndromeId), ['P001', 'P002']);
    final p001 = list.firstWhere((e) => e.syndromeId == 'P001');
    expect(p001.sessionCount, 2);
    expect(p001.removedAt, 200);
    expect(p001.syndromeName, isNotEmpty);

    final before = await db.select(db.activeProblems).get();
    final n = await repo.restoreSyndrome('P001');
    expect(n, 2);
    final after = await db.select(db.activeProblems).get();
    expect(after.length, before.length, reason: '恢复只 UPDATE，不产生重复行');
    final p1 = after.where((r) => r.syndromeId == 'P001');
    expect(p1.every((r) => r.removedAt == null), isTrue);
    expect(await repo.removedSyndromeIds(s1), isNot(contains('P001')));
    expect(await repo.listActiveProblems(s1), isNotEmpty);
  });

  test('T-20261214-01 R2 单会话 restoreProblem 不误清其他会话', () async {
    final s1 = await addSession();
    final s2 = await addSession();
    await insertProblem(s1, 'P001', removedAt: 100);
    await insertProblem(s2, 'P001', removedAt: 100);
    final n = await repo.restoreProblem(s1, 'P001');
    expect(n, 1);
    expect(await repo.removedSyndromeIds(s1), isEmpty);
    expect(await repo.removedSyndromeIds(s2), contains('P001'));
  });

  test('T-20261214-01 R3 恢复后可再次移除，且不存在 id 幂等返回 0', () async {
    final s1 = await addSession();
    await insertProblem(s1, 'P001');
    await repo.removeProblem(s1, 'P001');
    expect(await repo.removedSyndromeIds(s1), contains('P001'));
    await repo.restoreSyndrome('P001');
    expect(await repo.removedSyndromeIds(s1), isEmpty);
    await repo.removeProblem(s1, 'P001');
    expect(await repo.removedSyndromeIds(s1), contains('P001'));
    expect(await repo.restoreSyndrome('NOT-EXIST'), 0);
    expect(await repo.restoreProblem(s1, 'NOT-EXIST'), 0);
  });
}
