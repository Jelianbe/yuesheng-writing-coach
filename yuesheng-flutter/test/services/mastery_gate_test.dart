// ─────────────────────────────────────────────────────────────
// mastery_gate_test — 教学线 P0-1 软门控判定测试
//
// 覆盖 masteryEvidenceSatisfiedFromRow（顶层纯函数）+ countExplanationItems：
//   1. 无自评（三列皆空）→ 放行
//   2. 自评完整（信心 5 + 解释 2 条 + 迁移）→ 放行
//   3. 信心不足（rating 2）→ 拦截
//   4. 解释不足（1 条）→ 拦截
//   5. 迁移缺失 → 拦截
//   6. countExplanationItems 计数（句号族/换行/分号）
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/types/teaching_types.dart';

class _ThrowingRepo extends TrainingResultRepository {
  _ThrowingRepo(AppDatabase db) : super(db);
  @override
  Future<List<TrainingResultRow>> queryBySyndrome(
    String syndromeId, {
    int limit = 50,
  }) async => throw StateError('query failed');
}

TrainingResultRow mkRow({
  int? confidenceRating,
  String? explanationText,
  String? transferText,
}) {
  return TrainingResultRow(
    id: 'tr-test',
    sessionId: 's-test',
    suggestionId: null,
    syndromeId: 'P001',
    taskType: 'rewrite',
    userContent: '作答',
    result: 'passed',
    feedbackJson: null,
    score: null,
    confidenceRating: confidenceRating,
    explanationText: explanationText,
    transferText: transferText,
    createdAt: 0,
  );
}

void main() {
  group('MasteryGate.canMaster 四放行与低分拦截', () {
    late AppDatabase db;
    late TrainingResultRepository repo;
    late String sessionId;
    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = TrainingResultRepository(db);
      sessionId = await SessionRepository(db).createBlankSession();
    });
    tearDown(() async => db.close());

    Future<void> insert({TrainingSelfAssessment? selfAssessment}) =>
        repo.insertTrainingResult(
          InsertTrainingResultParams(
            sessionId: sessionId,
            syndromeId: 'P001',
            taskType: 'rewrite',
            userContent: '作答',
            result: 'passed',
            selfAssessment: selfAssessment,
          ),
        );

    test('仓储 null 放行', () async {
      expect(
        await const MasteryGate(null).canMaster(sessionId, 'P001'),
        isTrue,
      );
    });
    test('无记录放行', () async {
      expect(await MasteryGate(repo).canMaster(sessionId, 'P001'), isTrue);
    });
    test('查询失败留痕后放行', () async {
      expect(
        await MasteryGate(_ThrowingRepo(db)).canMaster(sessionId, 'P001'),
        isTrue,
      );
    });
    test('无自评放行', () async {
      await insert();
      expect(await MasteryGate(repo).canMaster(sessionId, 'P001'), isTrue);
    });
    test('低分自评拦截', () async {
      await insert(
        selfAssessment: const TrainingSelfAssessment(
          confidenceRating: 2,
          explanationText: '因为主语要明确。我删掉了情绪词。',
          transferText: '换成对话我会先写动作。',
        ),
      );
      expect(await MasteryGate(repo).canMaster(sessionId, 'P001'), isFalse);
    });
  });

  group('masteryEvidenceSatisfiedFromRow', () {
    test('#1 无自评（三列皆空）→ 放行', () {
      expect(
        masteryEvidenceSatisfiedFromRow(mkRow()),
        isTrue,
        reason: '旧数据/学员跳过自评不阻塞（渐进 + R-009）',
      );
    });

    test('#2 自评完整（信心 5 + 解释 2 条 + 迁移）→ 放行', () {
      final row = mkRow(
        confidenceRating: 5,
        explanationText: '因为主语要明确。我删掉了情绪词。',
        transferText: '换成对话我会先写动作。',
      );
      expect(masteryEvidenceSatisfiedFromRow(row), isTrue);
    });

    test('#3 信心不足（rating 2）→ 拦截', () {
      final row = mkRow(
        confidenceRating: 2,
        explanationText: '因为主语要明确。我删掉了情绪词。',
        transferText: '换成对话我会先写动作。',
      );
      expect(masteryEvidenceSatisfiedFromRow(row), isFalse);
    });

    test('#4 解释不足（1 条）→ 拦截', () {
      final row = mkRow(
        confidenceRating: 5,
        explanationText: '因为主语要明确。',
        transferText: '换成对话我会先写动作。',
      );
      expect(masteryEvidenceSatisfiedFromRow(row), isFalse);
    });

    test('#5 迁移缺失 → 拦截', () {
      final row = mkRow(
        confidenceRating: 5,
        explanationText: '因为主语要明确。我删掉了情绪词。',
      );
      expect(masteryEvidenceSatisfiedFromRow(row), isFalse);
    });

    test('#6 信心缺失但有解释+迁移 → 按 rating 0 拦截', () {
      final row = mkRow(
        explanationText: '因为主语要明确。我删掉了情绪词。',
        transferText: '换成对话我会先写动作。',
      );
      expect(masteryEvidenceSatisfiedFromRow(row), isFalse);
    });
  });

  group('countExplanationItems', () {
    test('#7 句号族计数（2 条）', () {
      expect(countExplanationItems('因为主语要明确。我删掉了情绪词。'), 2);
    });

    test('#8 换行/分号计数（3 条）', () {
      expect(countExplanationItems('主语要明确；\n我删掉了情绪词！\n还有节奏。'), 3);
    });

    test('#9 空/空白 → 0', () {
      expect(countExplanationItems(null), 0);
      expect(countExplanationItems('   '), 0);
      expect(countExplanationItems(''), 0);
    });
  });

  // ── T-20261201-01 / ADR-0016 AC3 跨会话证据隔离 ──────────────
  // 两维各起一条独立用例：若合在一条里，先失败的断言会掩盖另一维的红因。
  // 全程真实内存 DB + 真实仓储；created_at 用真实 DB update 钉死 t1<t2。
  group('MasteryGate.canMaster 跨会话证据隔离 [T-20261201-01]', () {
    late AppDatabase db;
    late TrainingResultRepository repo;
    late SessionRepository sessionRepo;
    const crossSyndrome = 'P-CROSS';
    const low = TrainingSelfAssessment(
      confidenceRating: 2,
      explanationText: '因为主语要明确。我删掉了情绪词。',
      transferText: '换成对话我会先写动作。',
    );
    const high = TrainingSelfAssessment(
      confidenceRating: 5,
      explanationText: '因为主语要明确。我删掉了情绪词。',
      transferText: '换成对话我会先写动作。',
    );
    final t1 = 1_700_000_000;
    final t2 = t1 + 100;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = TrainingResultRepository(db);
      sessionRepo = SessionRepository(db);
    });
    tearDown(() async => db.close());

    Future<void> insertAt({
      required String sid,
      required int createdAt,
      TrainingSelfAssessment? selfAssessment,
    }) async {
      final id = await repo.insertTrainingResult(
        InsertTrainingResultParams(
          sessionId: sid,
          syndromeId: crossSyndrome,
          taskType: 'rewrite',
          userContent: '作答',
          result: 'passed',
          selfAssessment: selfAssessment,
        ),
      );
      await (db.update(db.trainingResults)..where((t) => t.id.equals(id)))
          .write(TrainingResultsCompanion(createdAt: Value(createdAt)));
    }

    test('本会话无行 + 他会话低分最新 → 仍放行', () async {
      final sessionNoRows = await sessionRepo.createBlankSession();
      final sessionOther = await sessionRepo.createBlankSession();
      await insertAt(sid: sessionOther, createdAt: t2, selfAssessment: low);

      // 阳性对照：全库确有该症候的 latest 行，且属于他会话。
      final rows = await repo.queryBySyndrome(crossSyndrome, limit: 1);
      expect(rows, hasLength(1));
      expect(rows.first.sessionId, sessionOther, reason: '夹具前提：latest 为他会话行');

      expect(
        await MasteryGate(repo).canMaster(sessionNoRows, crossSyndrome),
        isTrue,
        reason: '四放行语义：本会话无该症候行 ⇒ 放行，不得读他会话低分行',
      );
    });

    test('本会话低分 + 他会话高分最新 → 仍拦截', () async {
      final sessionMine = await sessionRepo.createBlankSession();
      final sessionOther = await sessionRepo.createBlankSession();
      await insertAt(sid: sessionMine, createdAt: t1, selfAssessment: low);
      await insertAt(sid: sessionOther, createdAt: t2, selfAssessment: high);

      final allRows = await repo.queryBySyndrome(crossSyndrome);
      expect(allRows, hasLength(2), reason: '夹具前提：两会话各落一行');
      final rows = await repo.queryBySyndrome(crossSyndrome, limit: 1);
      expect(
        rows.single.sessionId,
        sessionOther,
        reason: '夹具前提：latest 为他会话高分行',
      );
      expect(rows.single.confidenceRating, 5, reason: '夹具前提：latest 为高分自评');

      expect(
        await MasteryGate(repo).canMaster(sessionMine, crossSyndrome),
        isFalse,
        reason: '跨会话高分不得放行本会话：本会话只有低分(t1)，不得读他会话高分(t2)',
      );
    });
  });
}
