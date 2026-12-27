// ─────────────────────────────────────────────────────────────
// DiagnosisScopeSheet 测试 — 范围与开销确认卡
//
// 守住：默认范围不被偷偷收窄、只报调用/tokens/耗时（不报钱）、
// 非法起止不许提交、快捷档只改输入不直接提交。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/diagnosis_scope.dart';
import 'package:writingcoach/widgets/diagnosis_scope_sheet.dart';

void main() {
  final chapters = [
    for (var i = 1; i <= 14; i++)
      ScopeChapter(id: 'c$i', title: '第$i章', words: 3000),
  ];

  Widget buildSheet({
    required ScopeConfirmCallback onConfirm,
    int from = 1,
    int to = 14,
  }) => MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => DiagnosisScopeSheet(
                manuscriptTitle: '测试书',
                chapters: chapters,
                initialFrom: from,
                initialTo: to,
                onConfirm: onConfirm,
              ),
            ),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('默认范围就是整段 1–14，不被偷偷收窄到前 3 章', (tester) async {
    await tester.pumpWidget(buildSheet(onConfirm: (_, _) {}));
    await open(tester);

    expect(find.text('诊断范围'), findsOneWidget);
    expect(find.textContaining('第 1–14 章'), findsOneWidget);
    expect(find.text('诊断这 14 章'), findsOneWidget);
    expect(find.text('前 3 章'), findsOneWidget, reason: '收窄选项在，但不是默认');
  });

  testWidgets('预估只报调用/tokens/耗时，不出现金额', (tester) async {
    await tester.pumpWidget(buildSheet(onConfirm: (_, _) {}));
    await open(tester);

    expect(find.textContaining('14 次调用'), findsOneWidget);
    expect(find.textContaining('tokens'), findsOneWidget);
    expect(find.textContaining('分钟'), findsWidgets);
    expect(find.textContaining('¥'), findsNothing);
    expect(find.textContaining('元'), findsNothing);
  });

  testWidgets('「前 3 章」只改输入，不自动提交', (tester) async {
    var confirmed = <int>[];
    await tester.pumpWidget(
      buildSheet(onConfirm: (f, t) => confirmed = [f, t]),
    );
    await open(tester);

    await tester.tap(find.text('前 3 章'));
    await tester.pumpAndSettle();

    expect(find.textContaining('第 1–3 章'), findsOneWidget);
    expect(find.text('诊断这 3 章'), findsOneWidget);
    expect(confirmed, isEmpty, reason: '快捷档不代用户点确认');
  });

  testWidgets('确认后回落 (起, 止)，且弹层关闭', (tester) async {
    var confirmed = <int>[];
    await tester.pumpWidget(
      buildSheet(onConfirm: (f, t) => confirmed = [f, t]),
    );
    await open(tester);

    await tester.tap(find.text('前 3 章'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断这 3 章'));
    await tester.pumpAndSettle();

    expect(confirmed, [1, 3]);
    expect(find.text('诊断范围'), findsNothing);
  });

  testWidgets('起止倒置 ⇒ 按钮禁用、提示合法性，不出预估', (tester) async {
    await tester.pumpWidget(buildSheet(onConfirm: (_, _) {}));
    await open(tester);

    final fromField = find.byType(TextField).first;
    final toField = find.byType(TextField).last;
    await tester.enterText(fromField, '9');
    await tester.enterText(toField, '4');
    await tester.pumpAndSettle();

    expect(find.text('范围不合法'), findsOneWidget);
    expect(find.textContaining('起始不晚于结束'), findsOneWidget);
    expect(find.textContaining('次调用'), findsNothing);
    final btn = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(btn.onPressed, isNull);
  });

  testWidgets('越界（超过 14 章）⇒ 同样不合法', (tester) async {
    await tester.pumpWidget(buildSheet(onConfirm: (_, _) {}));
    await open(tester);
    await tester.enterText(find.byType(TextField).last, '15');
    await tester.pumpAndSettle();
    expect(find.text('范围不合法'), findsOneWidget);
  });
}
