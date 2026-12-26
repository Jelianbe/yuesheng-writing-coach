// ─────────────────────────────────────────────────────────────
// 剧情层「另有 N 条被挡下」告知（2026-12-25，回执 §二十六）
//
// 缺陷现场：16 跑漂移实验里有一跑，27 条观察引文只有 4 条逐字命中本章正文，
// 剧情层被剔到只剩 1 条 —— 屏上只有「风格特征 1」，一个字都没说被挡下了 8 条。
// 用户会把「有但没进来」读成「本章就这一个现象」。
//
// 空态分支本就有「本章 N 条观察未通过引文校验」，但**只要还剩下 1 条**就静默。
// 本组用例钉的就是那个中间态：
//   1. 有条目 + 有被挡 ⇒ 出「另有 N 条」；
//   2. 有条目 + 无被挡 ⇒ 不出（不许给有观察的卡凭空加行）；
//   3. 两道闸都有 ⇒ 一句里分开报两个数（合并成一个数就说不清是谁挡的）；
//   4. 详情面板同口径（两处文案必须同时存在，否则卡与详情互相拆台）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet_parts.dart';
import 'package:writingcoach/widgets/diagnosis_plot_dropped_notice.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

/// 一条可上屏的观察（内容不参与断言，只用它让 `observations` 非空）。
const DiagnosisObservationCard _oneObservation = DiagnosisObservationCard(
  dimension: 'style',
  dimensionName: '风格特征',
  phenomenon: '全章两处对话改变了双方关系定性',
  readerImpact: '读者从这两句里读出关系走向',
  tier: 'style',
);

DiagnosisSummaryCardPayload _payload({
  int unbacked = 0,
  int rejected = 0,
  bool withObservation = true,
}) => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 0,
  watchCount: 0,
  styleCount: withObservation ? 1 : 0,
  diagnosisId: 'msg-dropped',
  observations: withObservation ? const [_oneObservation] : const [],
  unbackedObservationCount: unbacked,
  rejectedObservationCount: rejected,
);

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('卡体：有条目时也要说被挡下几条', () {
    testWidgets('剩下的 1 条 + 挡下 8 条 ⇒ 出「另有 8 条」', (tester) async {
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _payload(unbacked: 8))),
      );

      expect(find.byKey(kPlotDroppedNoticeKey), findsOneWidget);
      expect(find.text('另有 8 条观察的引文在本章正文里找不到原句，暂不判定'), findsOneWidget);
    });

    testWidgets('没有挡下 ⇒ 不出告知行', (tester) async {
      await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

      expect(find.byKey(kPlotDroppedNoticeKey), findsNothing);
    });

    testWidgets('两道闸都挡 ⇒ 一句里分别报数', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(payload: _payload(unbacked: 8, rejected: 3)),
        ),
      );

      expect(
        find.text('另有 8 条观察的引文在本章正文里找不到原句、3 条没写清次数或位置，暂不判定'),
        findsOneWidget,
      );
    });

    testWidgets('一条都没剩下时仍走原空态（不许与新告知重复上屏）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(unbacked: 8, withObservation: false),
          ),
        ),
      );

      expect(find.byKey(kPlotDroppedNoticeKey), findsNothing);
      expect(find.byKey(kPlotUnbackedKey), findsOneWidget);
      expect(find.text('本章 8 条观察未通过引文校验'), findsOneWidget);
    });
  });

  group('详情面板：同口径', () {
    testWidgets('组内条目不空 + 有挡下 ⇒ 出详情侧告知', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => detailPlotSection(
              context,
              _payload(unbacked: 3),
              groupKeys: const {},
            ),
          ),
        ),
      );

      expect(find.byKey(kDetailPlotDroppedKey), findsOneWidget);
      expect(find.text('另有 3 条观察的引文在本章正文里找不到原句，暂不判定'), findsOneWidget);
    });

    testWidgets('详情侧无挡下 ⇒ 不出', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) =>
                detailPlotSection(context, _payload(), groupKeys: const {}),
          ),
        ),
      );

      expect(find.byKey(kDetailPlotDroppedKey), findsNothing);
    });
  });

  group('文案成形', () {
    test('两计数皆 0 ⇒ null；单闸 / 双闸分别成形', () {
      expect(droppedObservationNoticeOf(_payload()), isNull);
      expect(
        droppedObservationNoticeOf(_payload(unbacked: 2)),
        '另有 2 条观察的引文在本章正文里找不到原句，暂不判定',
      );
      expect(
        droppedObservationNoticeOf(_payload(rejected: 1)),
        '另有 1 条观察没写清次数或位置，暂不判定',
      );
      expect(
        droppedObservationNoticeOf(_payload(unbacked: 2, rejected: 1)),
        '另有 2 条观察的引文在本章正文里找不到原句、1 条没写清次数或位置，暂不判定',
      );
    });

    test('两计数都随 payload 往返守恒（否则落库即失、重启后不再告知）', () {
      final back = DiagnosisSummaryCardPayload.fromJson(
        _payload(unbacked: 5, rejected: 2).toJson(),
      );

      expect(back.unbackedObservationCount, 5);
      expect(back.rejectedObservationCount, 2);
      expect(droppedObservationNoticeOf(back), isNotNull);
    });
  });
}
