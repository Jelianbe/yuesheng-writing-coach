// ─────────────────────────────────────────────────────────────
// range_diagnosis_summary 测试 — 累加读模型
//
// 守住舰长 2026-12-27 的三条累加口径：
//   · 严重度取最高（不取平均）；
//   · 频率分母 = 已诊断章数（不是总章数）；
//   · 排序 = 严重度降序 → 首次出现章号升序（不按发现顺序）。
// 另守：同章多轮只算一轮（重跑不虚增「反复」）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/range_diagnosis_summary.dart';

void main() {
  late AppDatabase db;
  late String msId;
  late List<String> chapterIds;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    msId = await ManuscriptRepository(db).createManuscript(title: '测试书');
    final chRepo = ChapterRepository(db);
    chapterIds = [];
    for (var i = 0; i < 4; i++) {
      chapterIds.add(
        await chRepo.createChapter(
          msId,
          title: '第${i + 1}章',
          content: '正文内容' * 40,
        ),
      );
    }
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's1', manuscriptId: Value(msId)));
  });

  tearDown(() async => db.close());

  /// 落一条诊断结果（syndromes 用最小合法 JSON）。
  Future<void> seedDiag(
    String chapterId, {
    required String syndromesJson,
    int timestamp = 100,
    String? targetRefType = 'chapter',
  }) => db
      .into(db.diagnosisResults)
      .insert(
        DiagnosisResultsCompanion.insert(
          id: 'd-$chapterId-$timestamp',
          sessionId: 's1',
          messageId: 'm-$chapterId-$timestamp',
          syndromes: Value(syndromesJson),
          targetRefType: Value(targetRefType),
          targetRefId: Value(chapterId),
          timestamp: Value(timestamp),
        ),
      );

  String one(String id, String severity, [String ev = '']) =>
      '[{"syndrome_id":"$id","name":"症候$id","severity":"$severity","evidence":["$ev"],"explanation":"x"}]';

  DiagnosisRun runOver(int from, int to) => DiagnosisRun(
    sessionId: 's1',
    manuscriptId: msId,
    chapterIds: chapterIds.sublist(from - 1, to),
    fromNo: from,
    toNo: to,
  );

  test('严重度取最高、频率=已诊断章数、按严重度与首次章号排序', () async {
    // P021 在 1、3 章（L2、L3）；P012 只在第 2 章（L3）
    await seedDiag(chapterIds[0], syndromesJson: one('P021', 'L2', '证据一'));
    await seedDiag(chapterIds[1], syndromesJson: one('P012', 'L3'));
    await seedDiag(chapterIds[2], syndromesJson: one('P021', 'L3', '证据三'));

    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 4)))!;

    expect(s.diagnosedChapters, 3);
    expect(s.totalChapters, 4);
    expect(s.progressLabel, '3/4 章', reason: '分母=范围内总章数');
    expect(s.isComplete, isFalse);

    // L3 两条：P012 首现第 2 章在前，P021 首现第 1 章… 同档按首现章号升序
    expect(s.rows.map((r) => r.syndromeId).toList(), ['P021', 'P012']);
    final p021 = s.rows.first;
    expect(p021.severity.value, 'L3', reason: '取最高，不是最后一条');
    expect(p021.chapterOrders, [1, 3]);
    expect(p021.chaptersLabel, '第 1、3 章');
    expect(p021.firstEvidence, '证据一', reason: '证据取首次出现章那条');
  });

  test('同章多轮只算一轮（重跑不虚增反复）', () async {
    await seedDiag(
      chapterIds[0],
      syndromesJson: one('P021', 'L2'),
      timestamp: 100,
    );
    await seedDiag(
      chapterIds[0],
      syndromesJson: one('P021', 'L3'),
      timestamp: 200,
    );

    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 4)))!;
    expect(s.rows.single.chapterCount, 1);
    expect(s.rows.single.severity.value, 'L3', reason: '取最新一轮');
  });

  test('范围外的章不计入（1–2 章的范围不统计第 3 章）', () async {
    await seedDiag(chapterIds[0], syndromesJson: one('P021', 'L2'));
    await seedDiag(chapterIds[2], syndromesJson: one('P021', 'L3'));

    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 2)))!;
    expect(s.diagnosedChapters, 1);
    expect(s.rows.single.chapterOrders, [1]);
    expect(s.canSpeakCrossChapter, isFalse, reason: '分母 1 章不许说跨章');
  });

  test('作品 ref 的判词不计入累加（只统计章节 ref）', () async {
    await seedDiag(
      chapterIds[0],
      syndromesJson: one('P021', 'L3'),
      targetRefType: 'manuscript',
    );
    await seedDiag(chapterIds[1], syndromesJson: one('P012', 'L2'));

    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 3)))!;
    expect(s.diagnosedChapters, 1, reason: '作品行 JOIN 不上章节，不计入');
    expect(s.rows.map((r) => r.syndromeId), ['P012']);
  });

  test('空轮也算已诊断（没查出问题的章也是样本）', () async {
    await seedDiag(chapterIds[0], syndromesJson: '[]');
    await seedDiag(chapterIds[1], syndromesJson: '[]');
    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 3)))!;
    expect(s.diagnosedChapters, 2);
    expect(s.rows, isEmpty);
  });

  test('空范围 / 无诊断行：不编造结论（rows 空、诊断为 0）', () async {
    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 2)))!;
    expect(s.diagnosedChapters, 0);
    expect(s.rows, isEmpty);
    expect(s.canSpeakCrossChapter, isFalse);
  });

  test('行不再拼内部编号/级别（批 D：describe 已删，学员只见中文名/章号/严重度）', () async {
    await seedDiag(
      chapterIds[0],
      syndromesJson:
          '[{"syndrome_id":"P021","name":"跳跃叙事","severity":"L3","evidence":[""],"explanation":"x"}]',
    );
    final s = (await buildRangeDiagnosisSummary(db: db, run: runOver(1, 4)))!;
    final row = s.rows.single;
    expect(row.chaptersLabel, '第 1 章');
    expect(row.severity.value, 'L3');
    expect(row.name, '跳跃叙事');
    expect(row.name, isNot(contains('P021')));
  });
}
