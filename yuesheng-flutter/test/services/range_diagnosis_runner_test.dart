// ─────────────────────────────────────────────────────────────
// range_diagnosis_runner 测试 — 逐章编排
//
// 守住三条口径：按阅读顺序跑、每章落进度、停/失败时已做的章不丢且重入只补。
// 这里用假诊断器，零 API（余额 -0.03 期间真实链路不可验，见 `.ai` 回执）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/range_diagnosis_runner.dart';

void main() {
  late AppDatabase db;
  late DiagnosisRunStore store;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = DiagnosisRunStore(db);
  });
  tearDown(() async => db.close());

  DiagnosisRun newRun() => const DiagnosisRun(
    sessionId: 's1',
    manuscriptId: 'm1',
    chapterIds: ['c1', 'c2', 'c3'],
    fromNo: 1,
    toNo: 3,
  );

  test('顺序跑完：回调顺序 = 阅读顺序，进度逐章落库', () async {
    final seen = <String>[];
    final progresses = <String>[];
    final runner = RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: (id) async => seen.add(id),
    );

    final outcome = await runner.run(
      newRun(),
      onProgress: (run) async => progresses.add(run.progressLabel),
    );

    expect(seen, ['c1', 'c2', 'c3']);
    expect(progresses, ['1/3 章', '2/3 章', '3/3 章']);
    expect(outcome.isCompleted, isTrue);
    expect(outcome.run.status, DiagnosisRunStatus.completed);
    expect((await store.load('s1'))!.isComplete, isTrue, reason: '收尾也落库');
  });

  test('中途按停：已跑章节保留，状态 cancelled，重入只补剩下的', () async {
    final seen = <String>[];
    final runner = RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: (id) async => seen.add(id),
    );

    final outcome = await runner.run(
      newRun(),
      shouldStop: () => seen.length >= 2,
    );

    expect(seen, ['c1', 'c2'], reason: '第三轮前就问停');
    expect(outcome.kind, RangeRunOutcomeKind.cancelled);
    final kept = (await store.load('s1'))!;
    expect(kept.doneChapterIds, ['c1', 'c2']);
    expect(kept.pendingChapterIds, ['c3']);

    // 重入：只补 c3，不重跑 c1/c2（不重花已花的钱）
    final again = await RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: (id) async => seen.add(id),
    ).run(kept);
    expect(seen, ['c1', 'c2', 'c3'], reason: '没有重跑');
    expect(again.isCompleted, isTrue);
  });

  test('某章失败：状态 paused、错误带回、已完成章保留、失败章留在 pending', () async {
    final runner = RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: (id) async {
        if (id == 'c2') throw StateError('上游 500');
      },
    );

    final outcome = await runner.run(newRun());

    expect(outcome.kind, RangeRunOutcomeKind.failed);
    expect(outcome.error, isA<StateError>());
    final kept = (await store.load('s1'))!;
    expect(kept.status, DiagnosisRunStatus.paused);
    expect(kept.doneChapterIds, ['c1']);
    expect(kept.pendingChapterIds, ['c2', 'c3'], reason: '失败章不能算完成');
  });

  test('空范围不崩（0 章 run 视为 completes，不写假进度）', () async {
    final runner = RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: (id) async {},
    );
    final outcome = await runner.run(
      const DiagnosisRun(
        sessionId: 's1',
        manuscriptId: 'm1',
        chapterIds: [],
        fromNo: 1,
        toNo: 0,
      ),
    );
    expect(outcome.kind, RangeRunOutcomeKind.completed);
    expect(outcome.run.doneCount, 0);
  });
}
