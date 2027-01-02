// ─────────────────────────────────────────────────────────────
// T-20270102-01：复发聚合默认作用域 = 作品级隔离（U1 ①）
//
// 验证要点：
//   1. 换作品首次出现不算复发（且证明旧「全库单序列」夹具确会误计）
//   2. 同作品内「好转→再犯」仍计复发
//   3. 未归属作品的会话自成一桶（互不计复发，桶内仍可复发）
//   4. 两个全局入口（GrowthService / DiagnosisRepository）同一口径
//   5. 跨作品合并后不给「较上次」严重度对比；单作品保留
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/syndrome_recurrence_query.dart';
import 'package:writingcoach/data/repositories/syndrome_recurrence_work_scope.dart';
import 'package:writingcoach/services/growth_service.dart';

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late ChapterRepository chapterRepo;
  late ManuscriptRepository manuscriptRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    chapterRepo = ChapterRepository(db);
    manuscriptRepo = ManuscriptRepository(db);
  });

  tearDown(() async => db.close());

  int nowSecTs() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<void> insertProblem({
    required String sessionId,
    required String syndromeId,
    required String status,
    required int createdAt,
    String severity = 'L2',
  }) async {
    await db
        .into(db.activeProblems)
        .insert(
          ActiveProblemsCompanion.insert(
            id: 'ap-${generateUuid()}',
            sessionId: sessionId,
            syndromeId: syndromeId,
            syndromeName: Value('症候$syndromeId'),
            severity: Value(severity),
            status: Value(status),
            confirmationStatus: const Value('confirmed'),
            createdAt: Value(createdAt),
          ),
        );
  }

  /// 建「作品 → 章节 → 章节会话」并返回会话 id。
  Future<String> sessionOfNewChapter(String manuscriptId, String title) async {
    final chapterId = await chapterRepo.createChapter(
      manuscriptId,
      title: title,
    );
    return sessionRepo.getOrCreateSessionForChapter(manuscriptId, chapterId);
  }

  group('作品级隔离复发聚合（T-20270102-01）', () {
    test('#1 换作品首次出现不算复发；旧全库口径确实会误计（夹具负控）', () async {
      final t = nowSecTs();
      final msA = await manuscriptRepo.createManuscript(title: '作品甲');
      final sA = await sessionOfNewChapter(msA, '甲1');
      await insertProblem(
        sessionId: sA,
        syndromeId: 'S001',
        status: 'resolved',
        createdAt: t - 3600,
      );
      final msB = await manuscriptRepo.createManuscript(title: '作品乙');
      final sB = await sessionOfNewChapter(msB, '乙1');
      await insertProblem(
        sessionId: sB,
        syndromeId: 'S001',
        status: 'active',
        createdAt: t,
      );

      final byWork = await querySyndromeRecurrencesByWork(db);
      expect(byWork.length, 1);
      expect(byWork.first.occurrences, 2);
      expect(byWork.first.recovered, 1);
      expect(byWork.first.recurrences, 0, reason: '跨作品不得计复发');

      // 负控：旧口径（不传 sessionIds 的单一全库序列）确实会把 B 计成复发
      // ⇒ 上面的 0 是隔离带来的，不是夹具造不出复发。
      final legacy = await querySyndromeRecurrences(db);
      expect(legacy.first.recurrences, 1, reason: '夹具本身必须能触发旧缺陷');
    });

    test('#2 同作品内「好转 → 再犯」仍计复发', () async {
      final t = nowSecTs();
      final ms = await manuscriptRepo.createManuscript(title: '作品甲');
      final s1 = await sessionOfNewChapter(ms, '甲1');
      await insertProblem(
        sessionId: s1,
        syndromeId: 'S001',
        status: 'resolved',
        createdAt: t - 3600,
      );
      final s2 = await sessionOfNewChapter(ms, '甲2');
      await insertProblem(
        sessionId: s2,
        syndromeId: 'S001',
        status: 'active',
        createdAt: t,
      );

      final byWork = await querySyndromeRecurrencesByWork(db);
      expect(byWork.length, 1);
      expect(byWork.first.occurrences, 2);
      expect(byWork.first.recurrences, 1);
      expect(byWork.first.rate, 1.0);
    });

    test('#3 未归属作品的会话自成一桶：与作品互不计，桶内仍可复发', () async {
      final t = nowSecTs();
      final ms = await manuscriptRepo.createManuscript(title: '作品甲');
      final sWork = await sessionOfNewChapter(ms, '甲1');
      await insertProblem(
        sessionId: sWork,
        syndromeId: 'S001',
        status: 'resolved',
        createdAt: t - 7200,
      );
      final free1 = await sessionRepo.createBlankSession(title: '对话一');
      await insertProblem(
        sessionId: free1,
        syndromeId: 'S001',
        status: 'active',
        createdAt: t - 3600,
      );
      await insertProblem(
        sessionId: free1,
        syndromeId: 'S002',
        status: 'resolved',
        createdAt: t - 3600,
      );
      final free2 = await sessionRepo.createBlankSession(title: '对话二');
      await insertProblem(
        sessionId: free2,
        syndromeId: 'S002',
        status: 'active',
        createdAt: t,
      );

      final byWork = await querySyndromeRecurrencesByWork(db);
      final s1 = byWork.firstWhere((r) => r.syndromeId == 'S001');
      expect(s1.occurrences, 2);
      expect(s1.recurrences, 0, reason: '作品会话与未归属会话不得互计复发');

      final s2 = byWork.firstWhere((r) => r.syndromeId == 'S002');
      expect(s2.occurrences, 2);
      expect(s2.recurrences, 1, reason: '未归属桶内好转后再犯仍计复发');
    });

    test('#4 两个全局入口同口径：GrowthService 与 DiagnosisRepository 都隔离', () async {
      final t = nowSecTs();
      final msA = await manuscriptRepo.createManuscript(title: '作品甲');
      final sA = await sessionOfNewChapter(msA, '甲1');
      await insertProblem(
        sessionId: sA,
        syndromeId: 'S001',
        status: 'resolved',
        createdAt: t - 3600,
      );
      final msB = await manuscriptRepo.createManuscript(title: '作品乙');
      final sB = await sessionOfNewChapter(msB, '乙1');
      await insertProblem(
        sessionId: sB,
        syndromeId: 'S001',
        status: 'active',
        createdAt: t,
      );

      final viaGrowth = await GrowthService(db).getSyndromeRecurrences();
      final viaRepo = await DiagnosisRepository(db).getSyndromeRecurrences();

      expect(viaGrowth.single.recurrences, 0);
      expect(viaRepo.single.recurrences, 0);
      expect(viaRepo.single.occurrences, viaGrowth.single.occurrences);
    });

    test('#5 跨作品合并后清空严重度对比；单作品仍保留上次/本次', () async {
      final t = nowSecTs();
      final msA = await manuscriptRepo.createManuscript(title: '作品甲');
      final sA = await sessionOfNewChapter(msA, '甲1');
      await insertProblem(
        sessionId: sA,
        syndromeId: 'S001',
        status: 'resolved',
        createdAt: t - 3600,
        severity: 'L3',
      );
      final msB = await manuscriptRepo.createManuscript(title: '作品乙');
      final sB = await sessionOfNewChapter(msB, '乙1');
      await insertProblem(
        sessionId: sB,
        syndromeId: 'S001',
        status: 'active',
        createdAt: t,
        severity: 'L2',
      );
      // 单作品内两次出现，用于对照保留行为
      final msC = await manuscriptRepo.createManuscript(title: '作品丙');
      final c1 = await sessionOfNewChapter(msC, '丙1');
      await insertProblem(
        sessionId: c1,
        syndromeId: 'S002',
        status: 'resolved',
        createdAt: t - 3600,
        severity: 'L3',
      );
      final c2 = await sessionOfNewChapter(msC, '丙2');
      await insertProblem(
        sessionId: c2,
        syndromeId: 'S002',
        status: 'active',
        createdAt: t,
        severity: 'L2',
      );

      final byWork = await querySyndromeRecurrencesByWork(db);
      final merged = byWork.firstWhere((r) => r.syndromeId == 'S001');
      expect(merged.previousSeverity, isNull);
      expect(merged.currentSeverity, isNull);

      final single = byWork.firstWhere((r) => r.syndromeId == 'S002');
      expect(single.previousSeverity, 'L3');
      expect(single.currentSeverity, 'L2');
    });
  });
}
