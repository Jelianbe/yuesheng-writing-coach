// T-20261214-01：教学资料页底部已移除聚合条 + 子集页恢复 widget 夹具
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/features/growth/diagnostic_reference_page.dart';
import 'package:writingcoach/providers/app_providers.dart';

void main() {
  testWidgets('T-20261214-01 W1 零态不渲染聚合条', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: DiagnosticReferenceListPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('removed-syndromes-entry')), findsNothing);
  });

  testWidgets('T-20261214-01 W2 有已移除条目 → 聚合条 → 子页点恢复清标', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final sid = await SessionRepository(db).createBlankSession();
    await db
        .into(db.activeProblems)
        .insert(
          ActiveProblemsCompanion.insert(
            id: 'ap-${generateUuid()}',
            sessionId: sid,
            syndromeId: 'P001',
            removedAt: Value(nowSec()),
            createdAt: Value(nowSec()),
          ),
        );
    final repo = DiagnosisRepository(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: DiagnosticReferenceListPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已移除 1 条 · 查看'), findsOneWidget);
    await tester.tap(find.byKey(const Key('removed-syndromes-entry')));
    await tester.pumpAndSettle();
    expect(find.text('已移除的问题'), findsOneWidget);
    await tester.tap(find.byKey(const Key('restore-P001')));
    await tester.pumpAndSettle();
    expect(await repo.removedSyndromeIds(sid), isEmpty);
    expect(find.text('暂无已移除的问题'), findsOneWidget);
  });
}
