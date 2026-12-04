// T-20261203-04：成长页空态门第三合取（contentChapterCount == 0）回归用例
//
// 缺陷：门禁原为 `totalSessions == 0 && activeProblems.isEmpty`，
// 而 `totalSessions` 是诊断会话数、`contentChapterCount` 是跨作品有正文章节数，
// 两义不重叠 ⇒ 「写了 N 章但 0 诊断」的用户被误判为新用户，永远看到空态。
// 甲案：门加第三合取 `contentChapterCount == 0`（净 +0~1 行）。
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/features/growth/growth_page.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget buildGrowthPage() => UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(home: GrowthPage()),
  );

  void setSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  /// 种 n 个有正文的章节（非 archived、content.trim() 非空）。
  Future<void> seedChapters(int n) async {
    await db.into(db.manuscripts).insert(ManuscriptsCompanion.insert(id: 'm1'));
    for (var i = 1; i <= n; i++) {
      await db
          .into(db.chapters)
          .insert(
            ChaptersCompanion.insert(
              id: 'c$i',
              manuscriptId: 'm1',
              title: Value('第$i章'),
              content: Value('正文内容$i'),
              wordCount: Value(4),
              status: Value('draft'),
            ),
          );
    }
  }

  // 方向一：有内容但 0 诊断 ⇒ 必须进就绪态（本卡修的洞，改前红）。
  testWidgets('N 章有内容 + 0 诊断 ⇒ 就绪态（能力画像）', (tester) async {
    setSurface(tester);
    await seedChapters(3);
    await tester.pumpWidget(buildGrowthPage());
    await tester.pumpAndSettle();

    expect(find.text('还没有写作记录'), findsNothing);
    expect(find.text('能力画像'), findsOneWidget);
    expect(find.textContaining('共 3 章有内容'), findsWidgets);
  });

  // 方向二：真空库（0 章 0 诊断 0 症候）⇒ 仍空态（真新用户引导不丢）。
  testWidgets('0 章 0 诊断 ⇒ 空态', (tester) async {
    setSurface(tester);
    await tester.pumpWidget(buildGrowthPage());
    await tester.pumpAndSettle();

    expect(find.text('还没有写作记录'), findsOneWidget);
  });

  // 老路径回归：0 章 + N 诊断（activeProblems 已清空）⇒ 仍就绪态，
  // 证明第三合取没有把「靠诊断历史进就绪态」的老路径弄坏。
  testWidgets('0 章 + 1 诊断（activeProblems 空）⇒ 就绪态（老路径不坏）', (tester) async {
    setSurface(tester);
    final sesRepo = SessionRepository(db);
    final diagRepo = DiagnosisRepository(db);
    final sid = await sesRepo.createBlankSession();
    final mid = await sesRepo.addMessage(sid, 'assistant', '诊断结果');
    await diagRepo.commitDiagnosis(
      DiagnosisInput(
        sessionId: sid,
        messageId: mid,
        syndromes: [
          {
            'syndrome_id': 's1',
            'name': '症候A',
            'severity': 'L2',
            'evidence': <String>[],
            'explanation': '',
          },
        ],
        suggestedActions: const ['建议1'],
        confidence: 0.85,
      ),
    );
    await db.delete(db.activeProblems).go();
    await tester.pumpWidget(buildGrowthPage());
    await tester.pumpAndSettle();

    expect(find.text('还没有写作记录'), findsNothing);
    expect(find.text('能力画像'), findsOneWidget);
  });
}
