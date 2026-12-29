// ─────────────────────────────────────────────────────────────
// 跨章一行上屏（2026-12-26，今晚任务单第 1 件）
//
// 钉四件事：
//   1. 三章各诊断一次 ⇒ 卡上出「这本书的问题不止本章：被动主角 出现在第 1、2、3 章（3/3 章）」；
//   2. **分母不足不说话**：只有 1 章时整行不渲染（不是显示 0/1，也不是说「本书没问题」）；
//   3. 有分母但无跨章条目（全 oneOff）⇒ 同样不渲染（nothing to say 就不说）；
//   4. 详情面板逐条列全，且与卡面同源（两处拆台就没人信）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_chapter_character_audit.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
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
      expect(find.text('这本书的问题不止本章：被动主角 出现在第 1、2、3 章（3/3 章）'), findsOneWidget);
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
      expect(text.indexOf('信息倾泻'), lessThan(text.indexOf('角色空心化')));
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
      expect(find.text('被动主角 出现在第 1、2、3 章（3/3 章）'), findsOneWidget);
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

  group('人物跨章一行（第 2 件）', () {
    testWidgets('两章写了不同年龄 ⇒ 卡上出人物行，号与值逐字可对', (tester) async {
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payloadWithChars(_ageShift()))),
      );

      expect(find.byKey(kCrossChapterCharacterKey), findsOneWidget);
      expect(
        find.text('人物前后不一致：黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」（2/3 章）'),
        findsOneWidget,
      );
    });

    testWidgets('两行同在 ⇒ 各占一个 Key，互不吞并', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payloadWithChars(
              _ageShift(),
              ledger: _threeChaptersSameSyndrome(),
            ),
          ),
        ),
      );

      expect(find.byKey(kCrossChapterNoticeKey), findsOneWidget);
      expect(find.byKey(kCrossChapterCharacterKey), findsOneWidget);
    });

    testWidgets('只有一章有断言 ⇒ 不渲染人物行（分母不足不说话）', (tester) async {
      final oneChapter = buildCrossChapterCharacterAudit(
        totalChapters: 3,
        claims: [(name: '黑山羊', attribute: '年龄', chapterOrder: 1, value: '17')],
      );
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payloadWithChars(oneChapter))),
      );

      expect(find.byKey(kCrossChapterCharacterKey), findsNothing);
      expect(find.textContaining('人物前后不一致'), findsNothing);
    });

    test('null / 空条目 ⇒ 文案 null；超过 3 条收口成「另有 N 个」', () {
      expect(characterShiftLineOf(null), isNull);
      expect(
        characterShiftLineOf(
          const CrossChapterCharacterAudit(totalChapters: 5, shifts: []),
        ),
        isNull,
      );

      final many = buildCrossChapterCharacterAudit(
        totalChapters: 4,
        claims: [
          for (final attr in ['年龄', '身高', '职业', '籍贯'])
            (name: '黑山羊', attribute: attr, chapterOrder: 1, value: '旧$attr'),
          for (final attr in ['年龄', '身高', '职业', '籍贯'])
            (name: '黑山羊', attribute: attr, chapterOrder: 4, value: '新$attr'),
        ],
      );
      final line = characterShiftLineOf(many)!;
      expect(line, startsWith('人物前后不一致：'));
      // 3 条明细两两之间 2 个「；」，加收口句 1 个 = 3（第 4 条不上屏）。
      expect('；'.allMatches(line).length, 3);
      expect(line, contains('另有 1 个属性也跨章变了'));
    });
  });

  group('详情面板：人物跨章逐条', () {
    testWidgets('每条一行 + 分母口径说明；与卡面同源', (tester) async {
      final audit = _ageShift();
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => Column(
              children: [
                detailCharacterShiftSection(context, audit) ??
                    const SizedBox.shrink(),
                crossChapterForCard(context, _payloadWithChars(audit)),
              ],
            ),
          ),
        ),
      );

      expect(find.byKey(kDetailCrossChapterCharacterKey), findsOneWidget);
      expect(find.text('黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」（2/3 章）'), findsOneWidget);
      expect(find.textContaining('分母是全书章数'), findsOneWidget);
      expect(find.text(characterShiftLineOf(audit)!), findsOneWidget);
    });

    testWidgets('两段都无 ⇒ 组合插入点返回 null（不留空段）', (tester) async {
      Widget? built;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) {
              built = crossChapterForDetail(context, _payloadWithChars(null));
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(built, isNull);
    });

    testWidgets('只有人物段 ⇒ 详情出人物段、不出分隔线空壳', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) =>
                crossChapterForDetail(
                  context,
                  _payloadWithChars(_ageShift()),
                ) ??
                const SizedBox.shrink(),
          ),
        ),
      );

      expect(find.byKey(kDetailCrossChapterCharacterKey), findsOneWidget);
      expect(find.byKey(kDetailCrossChapterKey), findsNothing);
    });
  });

  group('payload 往返：人物审计不许落库即失', () {
    test('toJson → fromJson 复原且文案不变', () {
      final audit = _ageShift();
      final back = DiagnosisSummaryCardPayload.fromJson(
        _payloadWithChars(audit).toJson(),
      );

      expect(back.crossChapterCharacters, isNotNull);
      expect(
        characterShiftLineOf(back.crossChapterCharacters),
        characterShiftLineOf(audit),
      );
    });

    test('无审计 ⇒ 不落 crossChapterCharacters 键', () {
      final json = _payloadWithChars(null).toJson();
      expect(json.containsKey('crossChapterCharacters'), isFalse);
    });

    test('剧情层回填（mergePlotLayer）不许把人物审计抹掉', () {
      final merged = const DiagnosisSummaryPayloadBuilder().mergePlotLayer(
        _payloadWithChars(_ageShift()),
        const SummaryObservationSnapshot(
          items: [],
          hasData: true,
          status: kObservationStatusPresent,
        ),
        forceUnavailable: false,
        failureIssue: null,
      );

      expect(merged.crossChapterCharacters, isNotNull);
      expect(
        characterShiftLineOf(merged.crossChapterCharacters),
        characterShiftLineOf(_ageShift()),
      );
    });
  });
}

/// 黑山羊的年龄：第 1 章 17、第 3 章 19（全书 3 章）。
CrossChapterCharacterAudit? _ageShift() => buildCrossChapterCharacterAudit(
  totalChapters: 3,
  claims: [
    (name: '黑山羊', attribute: '年龄', chapterOrder: 1, value: '17'),
    (name: '黑山羊', attribute: '年龄', chapterOrder: 3, value: '19'),
  ],
);

DiagnosisSummaryCardPayload _payloadWithChars(
  CrossChapterCharacterAudit? audit, {
  CrossChapterLedger? ledger,
}) => DiagnosisSummaryCardPayload(
  conclusion: '本章配角立得住，主角还没伸手',
  keepCount: 0,
  watchCount: 0,
  styleCount: 0,
  diagnosisId: 'msg-char',
  observationStatus: kObservationStatusPresent,
  crossChapter: ledger,
  crossChapterCharacters: audit,
);
