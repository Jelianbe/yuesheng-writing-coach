import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/diagnosis_run_stale.dart';

DiagnosisRun _run({required List<String> done}) => DiagnosisRun(
  sessionId: 's1',
  manuscriptId: 'm1',
  chapterIds: const ['c1', 'c2', 'c3'],
  fromNo: 1,
  toNo: 3,
  doneChapterIds: done,
);

void main() {
  group('retargetStale：正文变过的章退回 pending', () {
    test('三章指纹全对上 ⇒ run 原样返回（不白跑）', () {
      final run = _run(done: const ['c1', 'c2']);
      final out = retargetStale(
        run: run,
        currentHashes: const {'c1': 'a', 'c2': 'b', 'c3': 'c'},
        diagnosedHashes: const {'c1': 'a', 'c2': 'b'},
      );
      expect(identical(out, run), isTrue);
      expect(out.pendingChapterIds, ['c3']);
    });

    test('c2 改过 ⇒ 从 done 摘出，pending 变 c2、c3', () {
      final out = retargetStale(
        run: _run(done: const ['c1', 'c2', 'c3']),
        currentHashes: const {'c1': 'a', 'c2': 'b2', 'c3': 'c'},
        diagnosedHashes: const {'c1': 'a', 'c2': 'b', 'c3': 'c'},
      );
      expect(out.doneChapterIds, ['c1', 'c3']);
      expect(out.pendingChapterIds, ['c2']);
      expect(out.isComplete, isFalse);
    });

    test('上次没记指纹（存量行 chapter_hash 为 null）⇒ 保守判旧，重跑', () {
      final out = retargetStale(
        run: _run(done: const ['c1']),
        currentHashes: const {'c1': 'a'},
        diagnosedHashes: const {'c1': null},
      );
      expect(out.doneChapterIds, isEmpty);
      expect(out.pendingChapterIds, ['c1', 'c2', 'c3']);
    });

    test('查不到当前正文（章被删）⇒ 不留在 done，不静默当成已诊断', () {
      final out = retargetStale(
        run: _run(done: const ['c1', 'c2']),
        currentHashes: const {'c2': 'b'},
        diagnosedHashes: const {'c1': 'a', 'c2': 'b'},
      );
      expect(out.doneChapterIds, ['c2']);
    });

    test('没有任何 done ⇒ 原样返回', () {
      final run = _run(done: const []);
      final out = retargetStale(
        run: run,
        currentHashes: const {'c1': 'a'},
        diagnosedHashes: const {},
      );
      expect(identical(out, run), isTrue);
    });
  });

  group('DiagnosisRun.onlyDone：替换而非追加', () {
    test('onlyDone 把 done 换成给定集合，进度与 pending 跟着变', () {
      final run = _run(done: const ['c1', 'c2', 'c3']).onlyDone(const ['c1']);
      expect(run.doneChapterIds, ['c1']);
      expect(run.progressLabel, '1/3 章');
      expect(run.pendingChapterIds, ['c2', 'c3']);
    });
  });
}
