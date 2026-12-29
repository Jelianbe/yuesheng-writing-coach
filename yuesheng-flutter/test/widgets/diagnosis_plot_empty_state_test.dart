// ─────────────────────────────────────────────────────────────
// diagnosis_plot_empty_state_test — T-20261206-05 AC3 空态两分支可达性
//
// 锁定摘要卡两个空态分支都有可见标识、且互不串台：
//   - absent（本轮无剧情观察 · 无数据）→ kPlotAbsentKey
//   - present-empty（本轮剧情无异常 · 有记录无条目）→ kPlotClearKey
// 文案已批（2026-12-10 裁定二：统一为「本章」）：A1 = 本章暂无剧情观察记录（absent） / B1 = 本章剧情暂无明显可留意之处（clear）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/observation_tier.dart' show kTierKeep;
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

DiagnosisSummaryCardPayload _payload({
  required String status,
  bool withItems = false,
  int rejected = 0,
  int unbacked = 0,
}) => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: withItems ? 1 : 0,
  watchCount: 0,
  styleCount: withItems ? 1 : 0,
  diagnosisId: 'msg-1',
  observationStatus: status,
  rejectedObservationCount: rejected,
  unbackedObservationCount: unbacked,
  observations: withItems
      ? const [
          DiagnosisObservationCard(
            dimension: 'pacing_control',
            dimensionName: '节奏控制',
            phenomenon: '节奏偏平',
            evidence: ['前半段推进较慢'],
            readerImpact: '容易平淡',
            tier: 'keep',
          ),
        ]
      : const [],
);

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

// ── 详情面板三态（T-20261207-12：D1/D2 面板专用占位，与摘要卡 A1/B1 不同句）──

DiagnosisSummaryCardPayload _panelPayload({
  required String status,
  bool withItems = false,
  int rejected = 0,
  int unbacked = 0,
}) => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 0,
  watchCount: 0,
  styleCount: 0,
  diagnosisId: 'msg-1',
  observationStatus: status,
  rejectedObservationCount: rejected,
  unbackedObservationCount: unbacked,
  observations: withItems
      ? const [
          DiagnosisObservationCard(
            dimension: 'pacing_control',
            dimensionName: '节奏控制',
            phenomenon: '节奏偏平',
            evidence: ['前半段推进较慢'],
            readerImpact: '容易平淡',
            tier: 'keep',
          ),
        ]
      : const [],
);

Widget _panelHost(DiagnosisSummaryCardPayload payload) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => showDiagnosisDetailSheet(context, payload: payload),
        child: const Text('open'),
      ),
    ),
  ),
);

Future<void> _openPanel(
  WidgetTester tester,
  DiagnosisSummaryCardPayload payload,
) async {
  await tester.pumpWidget(_panelHost(payload));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('absent 分支：无数据占位标识可见，不串 clear 标识', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusAbsent),
        ),
      ),
    );

    expect(find.byKey(kPlotAbsentKey), findsOneWidget);
    expect(find.byKey(kPlotClearKey), findsNothing);
  });

  testWidgets('present 空条目分支：无异常占位标识可见，不串 absent 标识', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusPresent),
        ),
      ),
    );

    expect(find.byKey(kPlotClearKey), findsOneWidget);
    expect(find.byKey(kPlotAbsentKey), findsNothing);
  });

  testWidgets('有观察条目时：两个空态标识都不出现', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusPresent, withItems: true),
        ),
      ),
    );

    expect(find.byKey(kPlotAbsentKey), findsNothing);
    expect(find.byKey(kPlotClearKey), findsNothing);
  });

  testWidgets('面板 absent：剧情层标题 + D1 占位标识可见，不串 clear 标识', (tester) async {
    await _openPanel(tester, _panelPayload(status: kObservationStatusAbsent));

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.byKey(kDetailPlotAbsentKey), findsOneWidget);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
  });

  testWidgets('面板 present 空条目：剧情层标题 + D2 占位标识可见，不串 absent 标识', (tester) async {
    await _openPanel(tester, _panelPayload(status: kObservationStatusPresent));

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.byKey(kDetailPlotClearKey), findsOneWidget);
    expect(find.byKey(kDetailPlotAbsentKey), findsNothing);
  });

  testWidgets('面板有观察条目：两个空态标识都不出现，三档分组照常', (tester) async {
    await _openPanel(
      tester,
      _panelPayload(status: kObservationStatusPresent, withItems: true),
    );

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.byKey(kDetailPlotAbsentKey), findsNothing);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
    // F6 起分组标题是「标签 + 横线 + 条数」三段式，条数单独成 Text。
    expect(find.text(kTierKeep), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  // ── 舰长 2026-12-11 裁 D-4：卡体不得把「被拦」伪装成「没有可留意」 ──

  testWidgets('卡体 present 且观察全被可数硬拦：出带条数文案，不串 B1 空态', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusPresent, rejected: 3),
        ),
      ),
    );

    expect(find.byKey(kPlotRejectedKey), findsOneWidget);
    expect(find.text('本章 3 条观察未通过可数校验'), findsOneWidget);
    expect(find.byKey(kPlotClearKey), findsNothing);
    expect(find.text(kPlotObservationClearPlaceholder), findsNothing);
  });

  testWidgets('卡体 status 缺键（unknown）且无条目：不声称「无可留意」（不猜）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusUnknown),
        ),
      ),
    );

    expect(find.byKey(kPlotClearKey), findsNothing);
    expect(find.text(kPlotObservationClearPlaceholder), findsNothing);
    expect(find.byKey(kPlotRejectedKey), findsNothing);
  });

  // ── T-20261210-08 定稿：有观察但全部未通过可数校验 ⇒ 带条数空态 ──

  testWidgets('面板 present 且观察全被可数硬拦：出带条数空态，不串 D2 文案', (tester) async {
    await _openPanel(
      tester,
      _panelPayload(status: kObservationStatusPresent, rejected: 2),
    );

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.text('本章 2 条观察未通过可数校验'), findsOneWidget);
    expect(find.byKey(kDetailPlotRejectedKey), findsOneWidget);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
    expect(find.byKey(kDetailPlotAbsentKey), findsNothing);
  });

  testWidgets('面板 present 且 rejected=0：仍走既有 D2 空态，不出带条数文案', (tester) async {
    await _openPanel(tester, _panelPayload(status: kObservationStatusPresent));

    expect(find.byKey(kDetailPlotClearKey), findsOneWidget);
    expect(find.byKey(kDetailPlotRejectedKey), findsNothing);
    expect(find.textContaining('未通过可数校验'), findsNothing);
  });

  testWidgets('面板有可用观察条目：即使有被挡条数也不出空态文案', (tester) async {
    await _openPanel(
      tester,
      _panelPayload(
        status: kObservationStatusPresent,
        withItems: true,
        rejected: 1,
      ),
    );

    expect(find.byKey(kDetailPlotRejectedKey), findsNothing);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
  });

  // ── 2026-12-11：引文校验挡下的条数（与可数闸分开计数、分开文案）──

  testWidgets('卡体 present 且观察全被引文校验挡：出带条数文案，不串可数/clear 文案', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(status: kObservationStatusPresent, unbacked: 4),
        ),
      ),
    );

    expect(find.byKey(kPlotUnbackedKey), findsOneWidget);
    expect(find.text('本章有 4 条观察依据不足，这次先不计入'), findsOneWidget);
    expect(find.byKey(kPlotRejectedKey), findsNothing);
    expect(find.byKey(kPlotClearKey), findsNothing);
    expect(find.text(kPlotObservationClearPlaceholder), findsNothing);
  });

  testWidgets('面板 present 且观察全被引文校验挡：出带条数空态', (tester) async {
    await _openPanel(
      tester,
      _panelPayload(status: kObservationStatusPresent, unbacked: 2),
    );

    expect(find.byKey(kDetailPlotUnbackedKey), findsOneWidget);
    expect(find.text('本章有 2 条观察依据不足，这次先不计入'), findsOneWidget);
    expect(find.byKey(kDetailPlotRejectedKey), findsNothing);
    expect(find.byKey(kDetailPlotClearKey), findsNothing);
  });

  testWidgets('两道闸都有条数：可数闸优先出文案（不混成一个数）', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(
            status: kObservationStatusPresent,
            rejected: 1,
            unbacked: 5,
          ),
        ),
      ),
    );

    expect(find.byKey(kPlotRejectedKey), findsOneWidget);
    expect(find.text('本章 1 条观察未通过可数校验'), findsOneWidget);
    expect(find.byKey(kPlotUnbackedKey), findsNothing);
  });

  test('payload 往返：unbackedObservationCount 落库并在 fromJson 复原', () {
    final p = _payload(status: kObservationStatusPresent, unbacked: 3);
    final json = p.toJson();
    expect(json['unbackedObservationCount'], 3);
    final back = DiagnosisSummaryCardPayload.fromJson(
      Map<String, dynamic>.from(json),
    );
    expect(back.unbackedObservationCount, 3);
    // 0 不落键（与 rejectedObservationCount 同口径），读回默认 0。
    final zero = _payload(status: kObservationStatusPresent).toJson();
    expect(zero.containsKey('unbackedObservationCount'), isFalse);
    expect(
      DiagnosisSummaryCardPayload.fromJson(
        Map<String, dynamic>.from(zero),
      ).unbackedObservationCount,
      0,
    );
  });
}
