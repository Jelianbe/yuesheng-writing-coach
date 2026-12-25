// ─────────────────────────────────────────────────────────────
// 剧情层「生成中」第三态（2026-12-25，回执 §二十五）
//
// 缺陷现场：观察是异步尾任务，卡片先出屏、剧情层 25–40s 后才回填。旧版在窗口内
// 显示「本章暂无剧情观察记录」，把「还没跑完」说成「没有」——舰长据此判过
// 「我们的剧情层目前不够」，施工方也跟着误判一次。
//
// 本组用例钉四件事：
//   1. 窗口内卡片说「生成中」，不说「暂无」、不给「再观察一次」（点了也空转）；
//   2. 窗口过期后（自愈）回落「暂无」，不需要任何人回填；
//   3. 回填写回后 pending 清零，正常走条目渲染；
//   4. pending 两键往返守恒，否则落库即失、重启又变回「暂无」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet_parts.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

DiagnosisSummaryCardPayload _pendingPayload({DateTime? now}) {
  // 2026-12-25 修：原为硬编码 DateTime(2026,12,25,21,0,0)，窗口 = 21:02:30。
  // 仪器时钟一过那一刻，本组「窗口内」的用例就全部转红 —— 用例断言的是
  // 「窗口内应说生成中」，不是「21 点那一刻」。故基准取真实 now。
  final base = now ?? DateTime.now();
  return DiagnosisSummaryCardPayload(
    conclusion: '基本完整',
    keepCount: 0,
    watchCount: 0,
    styleCount: 0,
    diagnosisId: 'msg-pending',
    observationStatus: kObservationStatusAbsent,
    observationPendingUntil:
        base.add(kPlotObservationPendingWindow).millisecondsSinceEpoch ~/ 1000,
  );
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('卡体：生成中 vs 暂无', () {
    testWidgets('窗口内说「生成中」，不说「暂无」，不给重试', (tester) async {
      await tester.pumpWidget(
        _wrap(DiagnosisSummaryCard(payload: _pendingPayload())),
      );

      expect(find.byKey(kPlotPendingKey), findsOneWidget);
      expect(find.text(kPlotObservationPendingPlaceholder), findsOneWidget);
      expect(find.text(kPlotObservationAbsentPlaceholder), findsNothing);
      expect(find.byKey(kObservationRetryKey), findsNothing);
    });

    testWidgets('窗口过期即使没人回填也回落「暂无」', (tester) async {
      final expired = DiagnosisSummaryCardPayload(
        conclusion: '基本完整',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-expired',
        observationStatus: kObservationStatusAbsent,
        // 截止时刻已过（不给 now 参数 ⇒ 走真实时间，必过期）
        observationPendingUntil:
            DateTime.now()
                .subtract(const Duration(minutes: 5))
                .millisecondsSinceEpoch ~/
            1000,
      );
      await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: expired)));

      expect(find.byKey(kPlotPendingKey), findsNothing);
      expect(find.text(kPlotObservationAbsentPlaceholder), findsOneWidget);
      // 落定后才有「再观察一次」
      expect(find.byKey(kObservationRetryKey), findsOneWidget);
    });
  });

  group('详情面板：生成中', () {
    testWidgets('窗口内详情剧情层说「生成中」，不说「未能获取」', (tester) async {
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => detailPlotSection(
              context,
              _pendingPayload(),
              groupKeys: const {},
            ),
          ),
        ),
      );

      expect(find.byKey(kDetailPlotPendingKey), findsOneWidget);
      expect(find.text(kDetailPlotAbsentPlaceholder), findsNothing);
    });
  });

  group('语义与往返', () {
    test('observationPendingNow：窗口内 true，窗口后 false', () {
      final base = DateTime(2026, 12, 25, 21, 0, 0);
      final payload = _pendingPayload(now: base);

      expect(payload.observationPendingNow(base), isTrue);
      expect(
        payload.observationPendingNow(
          base
              .add(kPlotObservationPendingWindow)
              .subtract(const Duration(seconds: 1)),
        ),
        isTrue,
      );
      expect(
        payload.observationPendingNow(base.add(kPlotObservationPendingWindow)),
        isFalse,
      );
    });

    test('pending 两键往返守恒（漏写 = 落库即失、重启又变「暂无」）', () {
      final payload = _pendingPayload();
      final back = DiagnosisSummaryCardPayload.fromJson(payload.toJson());

      expect(back.observationPendingNow(), isTrue);
      expect(back.observationPendingUntil, payload.observationPendingUntil);
    });

    test('未 pending 时不落键（旧卡兼容，读侧缺键即 false）', () {
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '基本完整',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-plain',
      );
      final json = payload.toJson();

      expect(json.containsKey('observationPendingUntil'), isFalse);
      expect(
        DiagnosisSummaryCardPayload.fromJson(json).observationPendingNow(),
        isFalse,
      );
    });

    test('回填写回（mergePlotLayer）清掉 pending', () {
      final merged = const DiagnosisSummaryPayloadBuilder().mergePlotLayer(
        _pendingPayload(),
        const SummaryObservationSnapshot(
          items: [],
          hasData: true,
          status: kObservationStatusPresent,
        ),
        forceUnavailable: false,
        failureIssue: null,
      );

      expect(merged.observationPendingNow(), isFalse);
      expect(merged.observationPendingUntil, isNull);
    });
  });
}
