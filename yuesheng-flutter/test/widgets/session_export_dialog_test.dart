// ─────────────────────────────────────────────────────────────
// session_export_dialog 测试 — 多选 + 时间范围 + 空选禁用
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/features/app_settings/session_export_dialog.dart';

void main() {
  late AppDatabase db;
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  Future<void> seed() async {
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 'recent',
            title: const Value('最近会话'),
            updatedAt: Value(now),
          ),
        );
    await db
        .into(db.sessions)
        .insert(
          SessionsCompanion.insert(
            id: 'old',
            title: const Value('旧会话'),
            updatedAt: Value(now - 30 * 86400),
          ),
        );
  }

  testWidgets('默认不预选：导出按钮禁用；勾选一个后启用并回传选择', (tester) async {
    await seed();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SessionExportDialog(db: db)),
      ),
    );
    await tester.pumpAndSettle();

    // 两条都在
    expect(find.text('最近会话'), findsOneWidget);
    expect(find.text('旧会话'), findsOneWidget);

    final exportBtn = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '导出'),
    );
    expect(exportBtn.onPressed, isNull, reason: '空选必须禁用导出');

    // 勾选「最近会话」
    await tester.tap(find.text('最近会话'));
    await tester.pumpAndSettle();

    final enabledBtn = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '导出'),
    );
    expect(enabledBtn.onPressed, isNotNull);

    // 点导出 → 对话框关闭且不报错
    await tester.tap(find.widgetWithText(TextButton, '导出'));
    await tester.pumpAndSettle();
    expect(find.byType(SessionExportDialog), findsNothing);
  });

  testWidgets('时间范围切到近 7 天：旧会话被过滤掉', (tester) async {
    await seed();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SessionExportDialog(db: db)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('旧会话'), findsOneWidget);

    await tester.tap(find.text('近 7 天'));
    await tester.pumpAndSettle();

    expect(find.text('最近会话'), findsOneWidget);
    expect(find.text('旧会话'), findsNothing);
  });
}
