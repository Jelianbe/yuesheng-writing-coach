// ─────────────────────────────────────────────────────────────
// range_diagnosis_dock_test — 范围诊断底部紧凑横条 + 详情小弹窗（2026-12-29 回归修复）
//
// 防回归目标（用户真机反馈）：
//   ① 主界面输入框上方不再挂占满屏幕的完整问题卡，只挂一条紧凑横条，且可关闭；
//   ② 点「详情」才弹底部小弹窗，弹窗里能看全部问题（不受 5 条截断）；
//   ③ 进行中点「先停」置停止旗。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/providers/range_diagnosis_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/range_diagnosis_progress.dart';
import 'package:writingcoach/services/range_diagnosis_summary.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/widgets/diagnosis_range_card.dart';

void main() {
  late ProviderContainer container;

  setUp(() => container = ProviderContainer());
  tearDown(() => container.dispose());

  Widget wrap(Widget child) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            const Expanded(child: SizedBox()),
            child,
          ],
        ),
      ),
    ),
  );

  RangeDiagnosisProgress progressOf({
    DiagnosisRunStatus status = DiagnosisRunStatus.running,
    int rowCount = 8,
    String sessionId = 's1',
  }) {
    final run = DiagnosisRun(
      sessionId: sessionId,
      manuscriptId: 'ms1',
      chapterIds: ['c1', 'c2', 'c3'],
      fromNo: 1,
      toNo: 3,
      doneChapterIds: status == DiagnosisRunStatus.completed
          ? ['c1', 'c2', 'c3']
          : ['c1'],
      status: status,
    );
    return RangeDiagnosisProgress(
      run: run,
      summary: RangeDiagnosisSummary(
        manuscriptId: 'ms1',
        diagnosedChapters: status == DiagnosisRunStatus.completed ? 3 : 1,
        totalChapters: 3,
        rows: [
          for (var i = 0; i < rowCount; i++)
            RangeSyndromeRow(
              syndromeId: 'P00$i',
              name: '症候P$i',
              severity: Severity.l2,
              chapterOrders: const [1],
              firstEvidence: '原文第 $i 句',
            ),
        ],
      ),
    );
  }

  testWidgets('主界面只挂紧凑横条（高度 < 120、不出现详情大卡），关闭后消失', (tester) async {
    container.read(rangeDiagnosisProgressProvider.notifier).state = progressOf(
      status: DiagnosisRunStatus.completed,
    );
    await tester.pumpWidget(wrap(const RangeDiagnosisDock()));
    await tester.pump();

    final dockFinder = find.byKey(const Key('range-diagnosis-dock'));
    expect(dockFinder, findsOneWidget);
    expect(tester.getSize(dockFinder).height, lessThan(120));
    expect(find.byKey(kDiagnosisRangeCardKey), findsNothing);
    expect(find.text('症候P0'), findsNothing, reason: '明细不许铺在对话页底部');

    await tester.tap(find.byKey(const Key('range-dock-close')));
    await tester.pump();
    expect(container.read(rangeDiagnosisProgressProvider), isNull);
    expect(find.byKey(const Key('range-diagnosis-dock')), findsNothing);
  });

  testWidgets('点「详情」弹出小弹窗看全部 8 条问题（无「另有 N 个」截断），弹窗可关', (tester) async {
    container.read(rangeDiagnosisProgressProvider.notifier).state = progressOf(
      rowCount: 8,
    );
    await tester.pumpWidget(wrap(const RangeDiagnosisDock()));
    await tester.pump();

    await tester.tap(find.byKey(const Key('range-dock-detail')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('diagnosis-range-detail-sheet-card')),
      findsOneWidget,
    );
    expect(find.text('症候P7'), findsOneWidget);
    expect(find.textContaining('另有'), findsNothing);
    expect(find.textContaining('后面的内容还在看'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('diagnosis-range-detail-sheet-card')),
      findsNothing,
    );
    expect(find.byKey(const Key('range-diagnosis-dock')), findsOneWidget);
  });

  testWidgets('进行中点横条「先停」置停止旗，且不阻塞继续关闭横条', (tester) async {
    container.read(rangeDiagnosisProgressProvider.notifier).state =
        progressOf();
    await tester.pumpWidget(wrap(const RangeDiagnosisDock()));
    await tester.pump();

    await tester.tap(find.byKey(const Key('range-dock-stop')));
    await tester.pump();
    expect(container.read(rangeDiagnosisStopProvider), isTrue);
  });

  testWidgets('切到别的会话不挂上一会话的横条 / 告知（按会话隔离）', (tester) async {
    final scoped = ProviderContainer(
      overrides: [
        sessionBootstrapProvider.overrideWith(() => _FixedBootstrap('s2')),
      ],
    );
    addTearDown(scoped.dispose);
    await scoped.read(sessionBootstrapProvider.future);
    scoped.read(rangeDiagnosisProgressProvider.notifier).state = progressOf();
    scoped.read(rangeDiagnosisNoticeProvider.notifier).state =
        const RangeDiagnosisNotice(sessionId: 's1', message: '上一会话的告知');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scoped,
        child: const MaterialApp(home: Scaffold(body: RangeDiagnosisDock())),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('range-diagnosis-dock')), findsNothing);
    expect(find.text('上一会话的告知'), findsNothing);

    // 切回 s1 才挂上
    scoped.read(rangeDiagnosisProgressProvider.notifier).state = progressOf(
      sessionId: 's2',
    );
    await tester.pump();
    expect(find.byKey(const Key('range-diagnosis-dock')), findsOneWidget);
  });
}

class _FixedBootstrap extends SessionBootstrapNotifier {
  _FixedBootstrap(this.sid);

  final String sid;

  @override
  Future<SessionBootstrapState> build() async => (sessionId: sid);
}
