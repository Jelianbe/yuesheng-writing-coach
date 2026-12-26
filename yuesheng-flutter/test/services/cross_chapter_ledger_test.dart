// ─────────────────────────────────────────────────────────────
// cross_chapter_ledger_test — 跨章台账聚合（纯函数，零费用）
//
// 钉的是三条纪律（见 lib/services/cross_chapter_ledger.dart 文件头）：
//   1. 分母不足（诊断章 < 2）不出跨章结论；
//   2. 同章多轮只算一章（取最新一轮，否则重跑一次就虚增「反复」）；
//   3. 不产生新结论 —— 只在给定台账上计数与排序。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';

ChapterDiagnosisRun _run(
  String chapterId,
  int order,
  Set<String> ids, {
  int ts = 0,
  String? title,
}) => ChapterDiagnosisRun(
  chapterId: chapterId,
  chapterOrder: order,
  syndromeIds: ids,
  timestamp: ts,
  chapterTitle: title,
);

void main() {
  group('分母（纪律 1）', () {
    test('只诊断 1 章 ⇒ enoughChapters=false，structural 恒空', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028', 'P007'}),
      ]);
      expect(ledger.diagnosedChapterCount, 1);
      expect(ledger.enoughChapters, isFalse);
      expect(ledger.structural, isEmpty);
      // 单章数据下所有症候都只能进 oneOff
      expect(ledger.recurring, isEmpty);
      expect(ledger.oneOff.map((s) => s.syndromeId), ['P007', 'P028']);
    });

    test('0 章 ⇒ isEmpty 且不崩', () {
      final ledger = buildCrossChapterLedger(const []);
      expect(ledger.diagnosedChapterCount, 0);
      expect(ledger.enoughChapters, isFalse);
      expect(ledger.isEmpty, isTrue);
    });

    test('诊断 2 章 ⇒ enoughChapters=true，但 2 章反复不算结构性', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}),
        _run('c2', 2, {'P028'}),
      ]);
      expect(ledger.enoughChapters, isTrue);
      expect(ledger.recurring.single.syndromeId, 'P028');
      expect(ledger.recurring.single.chapterCount, 2);
      expect(ledger.structural, isEmpty);
    });
  });

  group('反复与结构性（阈值）', () {
    test('3 章都出现 ⇒ 进 structural', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}),
        _run('c2', 2, {'P028'}),
        _run('c3', 3, {'P028'}),
      ]);
      expect(ledger.structural.single.syndromeId, 'P028');
      expect(ledger.structural.single.chapterOrders, [1, 2, 3]);
    });

    test('recurring 按章数降序、同章数按 id 升序', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P002', 'P028', 'P007'}),
        _run('c2', 2, {'P028', 'P007'}),
        _run('c3', 3, {'P028'}),
      ]);
      expect(ledger.recurring.map((s) => s.syndromeId).toList(), [
        'P028',
        'P007',
      ]);
      expect(ledger.oneOff.map((s) => s.syndromeId).toList(), ['P002']);
    });

    test('空轮不制造症候（一章没查出问题不影响别章的计数）', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}),
        _run('c2', 2, const {}),
        _run('c3', 3, {'P028'}),
      ]);
      expect(ledger.diagnosedChapterCount, 3);
      expect(ledger.recurring.single.chapterOrders, [1, 3]);
      expect(ledger.recurring.single.chapterCount, 2);
    });
  });

  group('同章多轮（纪律 2）', () {
    test('同章两轮取最新一轮，不虚增章数', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}, ts: 100),
        _run('c1', 1, {'P028'}, ts: 200),
        _run('c2', 2, {'P028'}, ts: 300),
      ]);
      expect(ledger.diagnosedChapterCount, 2);
      expect(ledger.recurring.single.chapterCount, 2);
    });

    test('最新一轮若没报该症候，就按没报算（不并历史并集）', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}, ts: 100),
        _run('c1', 1, const {}, ts: 200),
        _run('c2', 2, {'P028'}, ts: 300),
      ]);
      expect(ledger.recurring, isEmpty);
      expect(ledger.oneOff.single.syndromeId, 'P028');
      expect(ledger.oneOff.single.chapterOrders, [2]);
    });

    test('同 timestamp 保留先出现的一条（稳定，不抖动）', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}, ts: 100),
        _run('c1', 1, {'P007'}, ts: 100),
        _run('c2', 2, {'P028'}, ts: 100),
      ]);
      expect(ledger.diagnosedChapterCount, 2);
      expect(ledger.recurring.single.syndromeId, 'P028');
    });
  });

  group('章号去重与脏输入', () {
    test('同一章号被拆成两个 chapterId ⇒ 按一章算（分母不虚高）', () {
      final ledger = buildCrossChapterLedger([
        _run('c1a', 1, {'P028'}),
        _run('c1b', 1, {'P007'}),
        _run('c2', 2, {'P028'}),
      ]);
      expect(ledger.diagnosedChapterCount, 2);
      expect(ledger.recurring.single.syndromeId, 'P028');
      expect(ledger.recurring.single.chapterCount, 2);
    });

    test('空白 syndrome id 被丢弃，不产生幽灵条目', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'  ', 'P028'}),
        _run('c2', 2, {'P028'}),
      ]);
      final all = [...ledger.recurring, ...ledger.oneOff];
      expect(all.map((s) => s.syndromeId), ['P028']);
    });
  });

  group('describe（有分母才说话）', () {
    test('三章反复：报「3/3 章」而不是「反复出现」', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}),
        _run('c2', 2, {'P028'}),
        _run('c3', 3, {'P028'}),
      ]);
      expect(
        ledger.recurring.single.describe(ledger.diagnosedChapterCount),
        'P028 出现在第 1 章、第 2 章、第 3 章（3/3 章）',
      );
    });

    test('两章里出现一次：分母仍是全书诊断章数', () {
      final ledger = buildCrossChapterLedger([
        _run('c1', 1, {'P028'}),
        _run('c2', 2, {'P028'}),
        _run('c3', 3, {'P028'}),
        _run('c4', 4, const {}),
        _run('c5', 5, const {}),
      ]);
      expect(
        ledger.recurring.single.describe(ledger.diagnosedChapterCount),
        'P028 出现在第 1 章、第 2 章、第 3 章（3/5 章）',
      );
    });
  });

  group('latestRunPerChapter', () {
    test('按章取最新；返回条数=章数', () {
      final out = latestRunPerChapter([
        _run('c1', 1, {'A'}, ts: 10),
        _run('c2', 2, {'B'}, ts: 20),
        _run('c1', 1, {'C'}, ts: 30),
      ]);
      expect(out.length, 2);
      expect(out.firstWhere((r) => r.chapterId == 'c1').syndromeIds, {'C'});
    });
  });
}
