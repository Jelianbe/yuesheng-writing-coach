// ─────────────────────────────────────────────────────────────
// diagnosis_range_card 测试 — 累加卡（一张卡边跑边长）
//
// 守舰长 2026-12-27 定的形态：
//   · 卡挂进度，进度只认 run；
//   · 证据带章节索引，问题随诊断推进叠加；
//   · 跑完同卡换挡成总评，不再说「还在看」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/range_diagnosis_progress.dart';
import 'package:writingcoach/services/range_diagnosis_summary.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/widgets/diagnosis_range_card.dart';

void main() {
  RangeSyndromeRow row(
    String id,
    Severity sev,
    List<int> orders, {
    String evidence = '原句',
  }) => RangeSyndromeRow(
    syndromeId: id,
    name: '症候$id',
    severity: sev,
    chapterOrders: orders,
    firstEvidence: evidence,
  );

  RangeDiagnosisSummary summary({
    int diagnosed = 1,
    int total = 14,
    List<RangeSyndromeRow> rows = const [],
  }) => RangeDiagnosisSummary(
    manuscriptId: 'ms1',
    diagnosedChapters: diagnosed,
    totalChapters: total,
    rows: rows,
  );

  DiagnosisRun run({
    int done = 1,
    int total = 14,
    int from = 1,
    DiagnosisRunStatus status = DiagnosisRunStatus.running,
  }) => DiagnosisRun(
    sessionId: 's1',
    manuscriptId: 'ms1',
    chapterIds: [for (var i = 0; i < total; i++) 'c$i'],
    fromNo: from,
    toNo: from + total - 1,
    doneChapterIds: [for (var i = 0; i < done; i++) 'c$i'],
    status: status,
  );

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('进行中：抬头说正在逐章看、进度条按 run 走、带早评尾句', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 3),
            summary: summary(
              diagnosed: 3,
              rows: [
                row('P012', Severity.l3, [1, 2, 3]),
                row('P021', Severity.l1, [2]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('正在逐章诊断'), findsOneWidget);
    expect(find.text('3/14 章'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(3 / 14, 1e-9));
    expect(find.textContaining('后面的内容还在看'), findsOneWidget);
    expect(find.text('严重'), findsOneWidget);
    expect(find.text('症候P012'), findsOneWidget);
  });

  testWidgets('证据带章节索引：章号清单 + 句内分母', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 2),
            summary: summary(
              diagnosed: 2,
              rows: [
                row('P012', Severity.l3, [1, 2], evidence: '他把剑放下'),
              ],
            ),
          ),
        ),
      ),
    );

    // 章号清单（右上）与句内描述（下方）都会出现「第 1、2 章」
    expect(find.textContaining('第 1、2 章'), findsWidgets);
    // 批 D：旧的「P0xx … · L2 · …（已读 N 章）」describe 行已删（编号/级别不再直出）
    expect(find.textContaining('已读'), findsNothing);
    expect(find.textContaining('他把剑放下'), findsOneWidget);
  });

  testWidgets('跑完：同卡换挡总评，进度满格，不再说还在看', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 14, status: DiagnosisRunStatus.completed),
            summary: summary(
              diagnosed: 14,
              rows: [
                row('P012', Severity.l3, [1, 5]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('范围诊断完成'), findsOneWidget);
    expect(find.textContaining('还在看'), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 1.0);
    expect(find.text('先停在这里'), findsNothing, reason: '跑完不该还给「停」按钮');
  });

  testWidgets('一条问题都没有：不说「本书没问题」，只说范围内没检出', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 1),
            summary: summary(diagnosed: 1),
          ),
        ),
      ),
    );

    expect(find.text('这个范围里没检出问题。'), findsNothing, reason: '还在跑就别说结论');
    expect(find.textContaining('继续往下看'), findsOneWidget);
  });

  testWidgets('0 章判词（跑完）：不说「没检出问题」，明示本轮没落下判词', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 0, status: DiagnosisRunStatus.completed),
            summary: summary(diagnosed: 0),
          ),
        ),
      ),
    );

    expect(find.text('这个范围里没检出问题。'), findsNothing);
    expect(find.textContaining('没有落下判词'), findsOneWidget);

    // summary 为 null 同口径：0 章判词也不许说「没检出问题」。
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 0, status: DiagnosisRunStatus.completed),
            summary: null,
          ),
        ),
      ),
    );
    expect(find.text('这个范围里没检出问题。'), findsNothing);
    expect(find.textContaining('没有落下判词'), findsOneWidget);
  });

  testWidgets('读过章但没报问题：保留「这个范围里没检出问题。」原句', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 3, status: DiagnosisRunStatus.completed),
            summary: summary(diagnosed: 3),
          ),
        ),
      ),
    );

    expect(find.text('这个范围里没检出问题。'), findsOneWidget);
  });

  testWidgets('中途失败暂停：不说正在逐章诊断，如实说停在哪章、剩几章没跑', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 1, total: 3, status: DiagnosisRunStatus.paused),
            summary: summary(
              diagnosed: 1,
              total: 3,
              rows: [
                row('P012', Severity.l2, [1]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('正在逐章诊断'), findsNothing);
    expect(find.textContaining('诊断中断 · 已看完 第 1 章'), findsOneWidget);
    expect(
      find.text('第 2 章没跑完就中断了，还剩 2 章没看；再说一次「诊断」会从这一章接着跑。'),
      findsOneWidget,
    );
  });

  testWidgets('一章都没跑完就暂停：抬头不挂「正在逐章诊断」，明示剩余章数', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 0, total: 3, status: DiagnosisRunStatus.paused),
            summary: summary(diagnosed: 0, total: 3),
          ),
        ),
      ),
    );

    expect(find.textContaining('正在逐章诊断'), findsNothing);
    expect(find.textContaining('诊断未能继续'), findsOneWidget);
    expect(
      find.text('第 1 章没跑完就中断了，还剩 3 章没看；再说一次「诊断」会从这一章接着跑。'),
      findsOneWidget,
    );
  });

  testWidgets('用户主动停与失败中断文案不同：主动停说「你停在这里」', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 1, total: 3, status: DiagnosisRunStatus.cancelled),
            summary: summary(diagnosed: 1, total: 3),
          ),
        ),
      ),
    );

    expect(find.textContaining('诊断中断'), findsNothing);
    expect(find.text('你停在这里，还剩 2 章没看；再说一次「诊断」会接着跑没完成的章。'), findsOneWidget);
  });

  testWidgets('问题过多时按上限收口，并说明「另有 N 个」', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 4),
            summary: summary(
              diagnosed: 4,
              rows: [
                for (var i = 0; i < kRangeCardMaxRows + 2; i++)
                  row('P0$i', Severity.l2, [1]),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('另有 2 个问题，展开看全部'), findsOneWidget);
    expect(find.text('症候P00'), findsOneWidget);
    expect(find.text('症候P06'), findsNothing, reason: '超过上限的不许挤进卡');
  });

  testWidgets('进行中可以停：按钮回调只触发一次', (tester) async {
    var stops = 0;
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 2),
            summary: summary(diagnosed: 2),
          ),
          onStop: () => stops++,
        ),
      ),
    );
    await tester.tap(find.text('先停在这里'));
    await tester.pump();
    expect(stops, 1);
  });

  testWidgets('短章：挂「判词只作参考」，非短章不出这句', (tester) async {
    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 1),
            summary: summary(diagnosed: 1),
            shortContent: true,
          ),
        ),
      ),
    );
    expect(find.textContaining('判词只作参考'), findsOneWidget);

    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 1),
            summary: summary(diagnosed: 1),
          ),
        ),
      ),
    );
    expect(find.textContaining('判词只作参考'), findsNothing);
  });

  testWidgets('告知卡：只展示一句实话，无交互', (tester) async {
    await tester.pumpWidget(
      host(const DiagnosisRangeNoticeCard(message: '这一轮没跑，没有落下判词。')),
    );
    expect(find.text('这一轮没跑，没有落下判词。'), findsOneWidget);
  });

  testWidgets('长名称/长句在 1080×2340 逻辑尺寸下不抛 RenderFlex 溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      host(
        DiagnosisRangeCard(
          progress: RangeDiagnosisProgress(
            run: run(done: 3, total: 14),
            summary: summary(
              diagnosed: 3,
              rows: [
                row(
                  'P012',
                  Severity.l3,
                  [1, 2, 3],
                  evidence: '这段证据句子被刻意写得很长很长，用来压一行在窄宽度下自动换行，验证不会把横向或纵向空间撑爆',
                ),
              ],
            ),
            shortContent: true,
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull, reason: '卡面任何一行都不该 RenderFlex 溢出');
  });
}
