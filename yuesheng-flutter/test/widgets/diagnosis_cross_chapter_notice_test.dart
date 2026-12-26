// ─────────────────────────────────────────────────────────────
// 跨章一行上屏（2026-12-26，今晚任务单第 1 件）
//
// 钉四件事：
//   1. 三章各诊断一次 ⇒ 卡上出「这本书的问题不止本章：P028 出现在第 1、2、3 章（3/3 章）」；
//   2. **分母不足不说话**：只有 1 章时整行不渲染（不是显示 0/1，也不是说「本书没问题」）；
//   3. 有分母但无跨章条目（全 oneOff）⇒ 同样不渲染（nothing to say 就不说）；
//   4. 详情面板逐条列全，且与卡面同源（两处拆台就没人信）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_cross_chapter_notice.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

/// 三章：第 1、2 章都报 P028，第 3 章报 P028 + P007（P007 只出现在 1 章 ⇒ oneOff）。
CrossChapterLedger _threeChaptersSameSyndrome() => buildCrossChapterLedger([
  const ChapterDiagnosisRun(
    chapterId: 'c1',
    chapterOrder: 1,
    syndromeIds: {'P028'},
    timestamp: 0,
  ),
  const ChapterDiagnosisRun(
    chapterId: 'c2',
    chapterOrder: 2,
    syndromeIds: {'P028'},
    timestamp: 0,
  ),
  const ChapterDiagnosisRun(
    chapterId: 'c3',
    chapterOrder: 3,
    syndromeIds: {'P028', 'P007'},
    timestamp: 0,
  ),
]);

DiagnosisSummaryCardPayload _payload(CrossChapterLedger? ledger) =>
    DiagnosisSummaryCardPayload(
      conclusion: '本章配角立得住，主角还没伸手',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: 'msg-cross',
      // 刻意留空观察：跨章行不依赖剧情层状态，独立成立。
      observationStatus: kObservationStatusPresent,
      crossChapter: ledger,
    );

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('卡面：三章反复要说话（带分母）', () {
    testWidgets('P028 三章都出现 ⇒ 出跨章一行，文案逐字带 3/3', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(payload: _payload(_threeChaptersSameSyndrome())),
        ),
      );

      expect(find.byKey(kCrossChapterNoticeKey), findsOneWidget);
      expect(find.text('这本书的问题不止本章：P028 出现在第 1、2、3 章（3/3 章）'), findsOneWidget);
    });

    testWidgets('只有 1 章诊断过 ⇒ 整行不渲染（分母不足不说话）', (tester) async {
      final single = buildCrossChapterLedger([
        const ChapterDiagnosisRun(
          chapterId: 'c1',
          chapterOrder: 1,
          syndromeIds: {'P028'},
          timestamp: 0,
        ),
      ]);
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payload(single))),
      );

      expect(find.byKey(kCrossChapterNoticeKey), findsNothing);
      // 也不许改口说「本书没问题」之类的反向结论
      expect(find.textContaining('不止本章'), findsNothing);
    });

    testWidgets('有 2 章但无跨章条目（各章各说各的）⇒ 不渲染', (tester) async {
      final disjoint = buildCrossChapterLedger([
        const ChapterDiagnosisRun(
          chapterId: 'c1',
          chapterOrder: 1,
          syndromeIds: {'P001'},
          timestamp: 0,
        ),
        const ChapterDiagnosisRun(
          chapterId: 'c2',
          chapterOrder: 2,
          syndromeIds: {'P002'},
          timestamp: 0,
        ),
      ]);
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payload(disjoint))),
      );

      expect(find.byKey(kCrossChapterNoticeKey), findsNothing);
    });

    testWidgets('无台账（读失败 / 旧消息）⇒ 不渲染', (tester) async {
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payload(null))),
      );

      expect(find.byKey(kCrossChapterNoticeKey), findsNothing);
    });
  });

  group('文案成形（纯函数）', () {
    test('最多列 2 个，其余收口成「另有 N 个问题也跨章」', () {
      final many = buildCrossChapterLedger([
        const ChapterDiagnosisRun(
          chapterId: 'c1',
          chapterOrder: 1,
          syndromeIds: {'P028', 'P002', 'P019', 'P007'},
          timestamp: 0,
        ),
        const ChapterDiagnosisRun(
          chapterId: 'c2',
          chapterOrder: 2,
          syndromeIds: {'P028', 'P002', 'P019', 'P007'},
          timestamp: 0,
        ),
      ]);
      final text = crossChapterNoticeOf(many)!;
      expect(text, startsWith('这本书的问题不止本章：'));
      expect(text, contains('另有 2 个问题也跨章'));
      // 排序：章数降序、同章数按 id 升序 ⇒ P002 先于 P007/P019/P028
      expect(text.indexOf('P002'), lessThan(text.indexOf('P007')));
    });

    test('null / 分母不足 / 无条目 ⇒ null（调用方据此不渲染）', () {
      expect(crossChapterNoticeOf(null), isNull);
      expect(
        crossChapterNoticeOf(
          buildCrossChapterLedger([
            const ChapterDiagnosisRun(
              chapterId: 'c1',
              chapterOrder: 1,
              syndromeIds: {'P028'},
              timestamp: 0,
            ),
          ]),
        ),
        isNull,
      );
      expect(crossChapterNoticeOf(buildCrossChapterLedger(const [])), isNull);
    });
  });

  group('详情面板：逐条列全', () {
    testWidgets('recurring 每条一行，并说明分母口径', (tester) async {
      final ledger = _threeChaptersSameSyndrome();
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) =>
                detailCrossChapterSection(context, ledger) ??
                const SizedBox.shrink(),
          ),
        ),
      );

      expect(find.byKey(kDetailCrossChapterKey), findsOneWidget);
      expect(find.text('P028 出现在第 1、2、3 章（3/3 章）'), findsOneWidget);
      expect(find.textContaining('只统计已经诊断过的章'), findsOneWidget);
    });

    testWidgets('分母不足 ⇒ 详情段整体不渲染（不留空段）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) =>
                detailCrossChapterSection(
                  context,
                  buildCrossChapterLedger([
                    const ChapterDiagnosisRun(
                      chapterId: 'c1',
                      chapterOrder: 1,
                      syndromeIds: {'P028'},
                      timestamp: 0,
                    ),
                  ]),
                ) ??
                const SizedBox.shrink(),
          ),
        ),
      );

      expect(find.byKey(kDetailCrossChapterKey), findsNothing);
    });
  });

  group('payload 往返：跨章行不许落库即失', () {
    test('toJson → fromJson 台账复原且文案不变', () {
      final ledger = _threeChaptersSameSyndrome();
      final back = DiagnosisSummaryCardPayload.fromJson(
        _payload(ledger).toJson(),
      );

      expect(back.crossChapter, isNotNull);
      expect(back.crossChapter!.diagnosedChapterOrders, [1, 2, 3]);
      expect(
        crossChapterNoticeOf(back.crossChapter),
        crossChapterNoticeOf(ledger),
      );
    });

    test('无台账 ⇒ 不落 crossChapter 键', () {
      expect(_payload(null).toJson().containsKey('crossChapter'), isFalse);
    });
  });
}
