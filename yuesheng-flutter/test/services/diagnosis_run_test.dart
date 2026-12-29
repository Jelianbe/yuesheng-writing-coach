// ─────────────────────────────────────────────────────────────
// diagnosis_run 测试 — 进度实体 + app_state 读写
//
// 零迁移口径（舰长 2026-12-27）：run 挂 app_state KV，不做新表。
// 这里守住三件事：进度只由 markDone 推进、重入不重跑、坏数据不造「假在跑」。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/services/diagnosis_run.dart';

DiagnosisRun newRun({List<String> ids = const ['c1', 'c2', 'c3']}) =>
    DiagnosisRun(
      sessionId: 's1',
      manuscriptId: 'm1',
      chapterIds: ids,
      fromNo: 1,
      toNo: ids.length,
    );

void main() {
  group('纯逻辑', () {
    test('markDone 推进进度且幂等；progressLabel 是唯一读数', () {
      var run = newRun();
      expect(run.progressLabel, '0/3 章');
      run = run.markDone('c1');
      expect(run.progressLabel, '1/3 章');
      run = run.markDone('c1');
      expect(run.doneCount, 1, reason: '重复标同一章不重复计数');
      expect(run.isComplete, isFalse);
    });

    test('pendingChapterIds 保持阅读顺序，不重跑已完成的章', () {
      final run = newRun().markDone('c2');
      expect(run.pendingChapterIds, ['c1', 'c3']);
    });

    test('跑满 = isComplete 且 pending 为空', () {
      var run = newRun();
      for (final id in ['c1', 'c2', 'c3']) {
        run = run.markDone(id);
      }
      expect(run.isComplete, isTrue);
      expect(run.pendingChapterIds, isEmpty);
    });

    test('fromJson：坏 JSON / 缺 session / 空章表 ⇒ null（不造假 run）', () {
      expect(DiagnosisRun.fromJson('not json'), isNull);
      expect(DiagnosisRun.fromJson('{}'), isNull);
      expect(
        DiagnosisRun.fromJson('{"sessionId":"s1","chapterIds":[]}'),
        isNull,
      );
    });

    test('rangeLabel：单章说「第 2 章」，不再出现「第 2–2 章」', () {
      const single = DiagnosisRun(
        sessionId: 's1',
        manuscriptId: 'm1',
        chapterIds: ['c2'],
        fromNo: 2,
        toNo: 2,
      );
      expect(single.rangeLabel, '第 2 章');
    });

    test('toJson ↔ fromJson 往返：状态与进度都留住', () {
      final run = newRun().markDone('c1').withStatus(DiagnosisRunStatus.paused);
      final back = DiagnosisRun.fromJson(jsonEncode(run.toJson()))!;
      expect(back.doneChapterIds, ['c1']);
      expect(back.status, DiagnosisRunStatus.paused);
      expect(back.rangeLabel, '第 1–3 章');
    });
  });

  group('DiagnosisRunStore（app_state KV）', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() async => db.close());

    test('save → load 往返；同名 key 覆盖而非新增', () async {
      final store = DiagnosisRunStore(db);
      await store.save(newRun());
      await store.save(newRun().markDone('c1'));
      final back = await store.load('s1');
      expect(back!.doneCount, 1);
      final rows = await db.select(db.appStates).get();
      expect(rows.length, 1, reason: '一个会话一行');
    });

    test('不同会话互不覆盖', () async {
      final store = DiagnosisRunStore(db);
      await store.save(newRun());
      await store.save(
        DiagnosisRun(
          sessionId: 's2',
          manuscriptId: 'm2',
          chapterIds: const ['x'],
          fromNo: 1,
          toNo: 1,
        ),
      );
      expect((await store.load('s1'))!.manuscriptId, 'm1');
      expect((await store.load('s2'))!.manuscriptId, 'm2');
    });

    test('clear 后 load 为 null', () async {
      final store = DiagnosisRunStore(db);
      await store.save(newRun());
      await store.clear('s1');
      expect(await store.load('s1'), isNull);
    });

    test(
      'recoverRunForSession：库里停在 running 但无存活跑批 ⇒ 降级 paused 并落盘（不再报假 running）',
      () async {
        final store = DiagnosisRunStore(db);
        await store.save(newRun().markDone('c1'));
        final recovered = await recoverRunForSession(store, 's1');
        expect(recovered, isNotNull);
        expect(recovered!.interrupted, isTrue);
        expect(recovered.run.status, DiagnosisRunStatus.paused);
        expect(recovered.run.doneChapterIds, ['c1']);
        final persisted = await store.load('s1');
        expect(
          persisted!.status,
          DiagnosisRunStatus.paused,
          reason: '导出/重开读到的是 paused',
        );
      },
    );

    test('recoverRunForSession：completed / 无记录 ⇒ 不改状态', () async {
      final store = DiagnosisRunStore(db);
      await store.save(newRun().withStatus(DiagnosisRunStatus.completed));
      final done = await recoverRunForSession(store, 's1');
      expect(done!.interrupted, isFalse);
      expect(done.run.status, DiagnosisRunStatus.completed);
      expect(await recoverRunForSession(store, 'no-such'), isNull);
    });
  });
}
