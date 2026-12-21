// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCard 渲染 / 计数行 / 详情入口测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

DiagnosisSummaryCardPayload _payload({
  bool withObservations = true,
  String? reviewNote,
  int failedChunks = 0,
  List<String>? goals,
  String? chapterTitle,
}) => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 2,
  watchCount: 1,
  styleCount: 3,
  diagnosisId: 'msg-1',
  currentGoals: goals,
  chapterTitle: chapterTitle,
  observations: withObservations
      ? [
          DiagnosisObservationCard(
            dimension: 'pacing_control',
            dimensionName: '节奏控制',
            phenomenon: '节奏偏平',
            evidence: const ['前半段推进较慢'],
            readerImpact: '容易让人觉得平淡',
            tier: 'keep',
          ),
          DiagnosisObservationCard(
            dimension: 'conflict_dynamics',
            dimensionName: '冲突动态',
            phenomenon: '冲突偏弱',
            evidence: const ['对抗不够明确'],
            readerImpact: '紧张感不足',
            tier: 'watch',
          ),
        ]
      : const [],
  syndromes: const [],
  advice: null,
  reviewNote: reviewNote,
  failedChunks: failedChunks,
);

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('渲染结论句', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));
    expect(find.text('基本完整'), findsOneWidget);
  });

  testWidgets('有观察时渲染三档计数（值得保留 / 需要留意 / 风格特征）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.text('值得保留 2'), findsOneWidget);
    expect(find.text('需要留意 1'), findsOneWidget);
    expect(find.text('风格特征 3'), findsOneWidget);
  });

  testWidgets('无观察时不渲染计数行', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard(payload: _payload(withObservations: false))),
    );

    expect(find.text('值得保留 2'), findsNothing);
    expect(find.text('需要留意 1'), findsNothing);
    expect(find.text('风格特征 3'), findsNothing);
  });

  testWidgets('点「查看详情」打开详情面板', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    await tester.tap(find.text(kSummaryEntry));
    await tester.pumpAndSettle();

    expect(find.text('诊断详情'), findsOneWidget);
  });

  testWidgets('点档位计数 chip 打开详情面板', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    await tester.tap(find.text('需要留意 1'));
    await tester.pumpAndSettle();

    expect(find.text('诊断详情'), findsOneWidget);
  });

  testWidgets('解析失败兜底空卡：不崩溃、不渲染结论', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard.fromMessageContent('not-a-json')),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('基本完整'), findsNothing);
  });

  testWidgets('空态 + reviewNote：渲染复核备注，不回落「未发现显著问题」', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(
          payload: _payload(
            withObservations: false,
            reviewNote: '本章可判项 6 条，其中 2 条整章复核不成立',
          ),
        ),
      ),
    );

    expect(find.text('本章可判项 6 条，其中 2 条整章复核不成立'), findsOneWidget);
    expect(find.text('本次未发现显著问题'), findsNothing);
  });

  testWidgets('有症候 + 地板备注：floorCopy 文案可见', (tester) async {
    await tester.pumpWidget(
      _wrap(
        DiagnosisSummaryCard(payload: _payload(reviewNote: '本次可判项偏少（2 条）')),
      ),
    );

    expect(find.text('本次可判项偏少（2 条）'), findsOneWidget);
  });

  testWidgets('reviewNote 为 null：不渲染备注文案（不造空行）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.text('本次可判项偏少（2 条）'), findsNothing);
    expect(find.text('本章可判项 6 条，其中 2 条整章复核不成立'), findsNothing);
  });

  testWidgets('failedChunks > 0：渲染部分失败提示条（key + 文案双断言）', (tester) async {
    await tester.pumpWidget(
      _wrap(DiagnosisSummaryCard(payload: _payload(failedChunks: 2))),
    );

    expect(find.byKey(kFailedChunksNoticeKey), findsOneWidget);
    expect(find.text('本轮有 2 段内容未解析成功，诊断结果可能不完整。'), findsOneWidget);
  });

  testWidgets('failedChunks == 0：不渲染部分失败提示条（不造空节点）', (tester) async {
    await tester.pumpWidget(_wrap(DiagnosisSummaryCard(payload: _payload())));

    expect(find.byKey(kFailedChunksNoticeKey), findsNothing);
    expect(find.textContaining('未解析成功'), findsNothing);
  });

  // ───────────────────────────────────────────────────────────
  // T-20261219-21：本章练习项（B 系统推荐 + A 就地勾选 · 零 schema）
  // ───────────────────────────────────────────────────────────
  group('本章练习项', () {
    testWidgets('有 items：标题 + 逐条文本可见，未勾选态是空方框', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: const ['把第二段对话拆成两拍', '删掉一句解释性独白']),
          ),
        ),
      );

      expect(find.byKey(kUserGoalBlockKey), findsOneWidget);
      expect(find.text(kUserGoalBlockTitle), findsOneWidget);
      expect(find.text('把第二段对话拆成两拍'), findsOneWidget);
      expect(find.text('删掉一句解释性独白'), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(2));
      expect(find.byIcon(Icons.check_box), findsNothing);
    });

    testWidgets('无 items（null / 空列表）：整块不渲染，不造空区', (tester) async {
      for (final goals in <List<String>?>[null, const []]) {
        await tester.pumpWidget(
          _wrap(DiagnosisSummaryCard(payload: _payload(goals: goals))),
        );
        expect(find.byKey(kUserGoalBlockKey), findsNothing);
        expect(find.text(kUserGoalBlockTitle), findsNothing);
      }
    });

    testWidgets('必红③-a 勾选后同作用域重建 ⇒ 勾选保留', (tester) async {
      final goals = const ['把第二段对话拆成两拍', '删掉一句解释性独白'];
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: goals, chapterTitle: '第一章'),
          ),
        ),
      );

      await tester.tap(find.byKey(userGoalItemKey(0)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);

      // 同一轮诊断 + 同一章：父级重建（新 widget 实例）不得抹掉勾选。
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: goals, chapterTitle: '第一章'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsOneWidget);
      expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
    });

    testWidgets('必红③-b 换章 ⇒ 勾选清空', (tester) async {
      final goals = const ['把第二段对话拆成两拍', '删掉一句解释性独白'];
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: goals, chapterTitle: '第一章'),
          ),
        ),
      );

      await tester.tap(find.byKey(userGoalItemKey(0)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsOneWidget);

      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: goals, chapterTitle: '第二章'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsNothing);
      expect(find.byIcon(Icons.check_box_outline_blank), findsNWidgets(2));
    });

    testWidgets('必红③-c 再点一次 ⇒ 取消勾选（可反复）', (tester) async {
      await tester.pumpWidget(
        _wrap(
          DiagnosisSummaryCard(
            payload: _payload(goals: const ['把第二段对话拆成两拍'], chapterTitle: '第一章'),
          ),
        ),
      );

      await tester.tap(find.byKey(userGoalItemKey(0)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsOneWidget);

      await tester.tap(find.byKey(userGoalItemKey(0)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_box), findsNothing);
    });

    test('必红④-a 区块标题不含裸「目标」二字（目标字数属 GoalDialog）', () {
      expect(
        kUserGoalBlockTitle.contains('目标'),
        isFalse,
        reason: '「目标」是 GoalDialog（目标字数）的专用词；摘要卡文案不得借用。',
      );
    });

    test('必红④-b lib/** 里 currentGoals/current_goals 不出现在目标字数链路', () {
      final root = Directory('lib');
      final hitFiles = <String>[];
      for (final entity in root.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final text = entity.readAsStringSync();
        if (text.contains('currentGoals') || text.contains('current_goals')) {
          hitFiles.add(entity.path.replaceAll(r'\', '/'));
        }
      }
      expect(hitFiles, isNotEmpty, reason: '扫描自身失效（一个文件都没扫到 ⇒ 判据空转）');
      final goalChain = hitFiles
          .where(
            (p) =>
                p.contains('goal_dialog') ||
                p.contains('writing_page_scaffold') ||
                p.contains('writing_page_status_controller'),
          )
          .toList();
      expect(
        goalChain,
        isEmpty,
        reason: '本章练习项字段与 GoalDialog（目标字数）链路必须零耦合：$goalChain',
      );
      for (final p in hitFiles) {
        expect(p.startsWith('lib/'), isTrue, reason: '路径口径须为 lib/ 相对路径（实际 $p）');
      }
    });
  });
}
