// ─────────────────────────────────────────────────────────────
// range_diagnosis_progress 测试 — 范围诊断的一条完整链（数据层）
//
// 这条链此前从没在同一个测试里跑通过：范围 → 逐章诊断（假实现落库）
// → 每章后重算累加 → 进度快照 → 早评尾句 → 跑完总评。
// 这里用真库（内存 drift）+ 假 diagnoser，证明「卡片可以一章一章长出来」。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/range_diagnosis_progress.dart';
import 'package:writingcoach/services/range_diagnosis_runner.dart';

void main() {
  late AppDatabase db;
  late String msId;
  late List<String> chapterIds;
  late DiagnosisRunStore store;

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
          content: '正文' * 50,
        ),
      );
    }
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's1', manuscriptId: Value(msId)));
    store = DiagnosisRunStore(db);
  });

  tearDown(() async => db.close());

  DiagnosisRun runOver(int from, int to, {String status = 'running'}) =>
      DiagnosisRun(
        sessionId: 's1',
        manuscriptId: msId,
        chapterIds: chapterIds.sublist(from - 1, to),
        fromNo: from,
        toNo: to,
        status: DiagnosisRunStatus.values.firstWhere((s) => s.name == status),
      );

  String one(String id, String severity) =>
      '[{"syndrome_id":"$id","name":"症候$id","severity":"$severity","evidence":["第x章原文"],"explanation":"x"}]';

  /// 假诊断器：把「这一章诊断出了什么」直接写进 diagnosis_results。
  /// 章 1 出 P012(L2)、章 2 出 P012(L3)+P021(L1)、章 3 出 P021(L3)。
  Future<void> Function(String) fakeDiagnoser({List<String>? calls}) {
    return (chapterId) async {
      calls?.add(chapterId);
      final idx = chapterIds.indexOf(chapterId) + 1;
      final json = switch (idx) {
        1 => one('P012', 'L2'),
        2 =>
          '[{"syndrome_id":"P012","name":"症候P012","severity":"L3","evidence":["二"],"explanation":"x"},'
              '{"syndrome_id":"P021","name":"症候P021","severity":"L1","evidence":["二"],"explanation":"x"}]',
        3 => one('P021', 'L3'),
        _ => '[]',
      };
      await db
          .into(db.diagnosisResults)
          .insert(
            DiagnosisResultsCompanion.insert(
              id: 'd-$chapterId',
              sessionId: 's1',
              messageId: 'm-$chapterId',
              syndromes: Value(json),
              targetRefType: const Value('chapter'),
              targetRefId: Value(chapterId),
              timestamp: Value(100 + idx),
            ),
          );
    };
  }

  test('逐章推进 ⇒ 每次快照的问题集合单调累加，跑完给总评', () async {
    final snaps = <RangeDiagnosisProgress>[];
    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: fakeDiagnoser(),
    );

    final outcome = await coord.run(
      runOver(1, 3),
      onProgress: (p) => snaps.add(p),
    );

    expect(outcome.isCompleted, isTrue);
    // 3 章 ⇒ 3 次中间快照 + 1 次收尾
    expect(snaps.length, 4);
    expect(
      [for (final s in snaps) s.progressLabel],
      ['1/3 章', '2/3 章', '3/3 章', '3/3 章'],
    );

    // 第 1 次快照：只有 P012（L2），分母 1 章
    final s1 = snaps.first;
    expect(s1.isRunning, isTrue);
    expect(s1.summary!.diagnosedChapters, 1);
    expect([for (final r in s1.summary!.rows) r.syndromeId], ['P012']);
    expect(s1.summary!.canSpeakCrossChapter, isFalse, reason: '1 章不许说跨章');

    // 第 2 次：P012 升到 L3 且频率 2/2，P021 出现
    final s2 = snaps[1];
    expect(s2.summary!.diagnosedChapters, 2);
    expect(s2.summary!.canSpeakCrossChapter, isTrue);
    final p012 = s2.summary!.rows.firstWhere((r) => r.syndromeId == 'P012');
    expect(p012.severity.index, 2, reason: '同症候取最高严重度，不取平均');
    expect(p012.chapterOrders, [1, 2]);

    // 收尾：跑完 ⇒ 不再说「还在看」，早评让位给总评
    final last = snaps.last;
    expect(last.isRunning, isFalse);
    expect(last.earlyNote, isNull);
    expect(last.summary!.isComplete, isTrue);
    expect(
      [for (final r in last.summary!.rows) r.syndromeId],
      ['P012', 'P021'],
      reason: 'P012 最高 L3、首次第 1 章，排在 P021（L3、首次第 2 章）前',
    );
  });

  test('中间快照带早评尾句，且章号由 run 推出（不写死「前三章」）', () async {
    final snaps = <RangeDiagnosisProgress>[];
    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: fakeDiagnoser(),
    );

    await coord.run(runOver(2, 4), onProgress: (p) => snaps.add(p));

    expect(snaps[0].earlyNote, contains('第 2 章'), reason: '首章是第 2 章就不许说第 1 章');
    expect(snaps[1].earlyNote, contains('第 2–3 章'));
    expect(snaps[2].earlyNote, isNull, reason: '三章跑完就不再是「还在看」');
    expect(snaps[3].earlyNote, isNull, reason: '跑完不再说还在看');
  });

  test('中途失败 ⇒ 已跑的章保留、run 落 paused、不重跑', () async {
    var n = 0;
    final calls = <String>[];
    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: (id) async {
        calls.add(id);
        if (++n == 2) throw StateError('模型挂了');
        await fakeDiagnoser()(id);
      },
    );

    final outcome = await coord.run(runOver(1, 3));

    expect(outcome.kind, RangeRunOutcomeKind.failed);
    expect(outcome.run.status, DiagnosisRunStatus.paused);
    expect(outcome.run.doneChapterIds, [chapterIds[0]]);
    final persisted = await store.load('s1');
    expect(persisted!.doneChapterIds, [chapterIds[0]], reason: '进度要落盘，不能只在内存');

    // 重入：只补没跑的章
    calls.clear();
    final coord2 = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: fakeDiagnoser(calls: calls),
    );
    await coord2.run(persisted);
    expect(calls, [chapterIds[1], chapterIds[2]]);
  });

  test('用户按停 ⇒ cancelled，已跑的章保留', () async {
    final calls = <String>[];
    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: fakeDiagnoser(calls: calls),
    );

    final outcome = await coord.run(
      runOver(1, 4),
      shouldStop: () => calls.length >= 2,
    );

    expect(outcome.kind, RangeRunOutcomeKind.cancelled);
    expect(outcome.run.doneChapterIds.length, 2);
    expect(outcome.run.status, DiagnosisRunStatus.cancelled);
  });

  test('rangeEarlyNote 的口径边界', () {
    expect(rangeEarlyNote(runOver(1, 3)), isNull, reason: '一章没跑不许说结论');
    expect(
      rangeEarlyNote(runOver(1, 3).markDone(chapterIds[0])),
      contains('第 1 章'),
    );
    expect(
      rangeEarlyNote(
        runOver(
          1,
          3,
        ).markDone(chapterIds[0]).withStatus(DiagnosisRunStatus.paused),
      ),
      isNull,
      reason: '已停就不许说「后面的内容还在看」',
    );
    expect(
      rangeEarlyNote(
        runOver(1, 2).markDone(chapterIds[0]).markDone(chapterIds[1]),
      ),
      isNull,
    );
  });
}
