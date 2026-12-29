// ─────────────────────────────────────────────────────────────
// 批 E：练习结果指示器与 `training_results` 真源对齐（重进/重启不丢）
//
// 覆盖：
//   1. 会话有落库结果 → hydrate 后指示器数据源（state.trainingResult）恢复；
//   2. 无落库结果 → 保持 null（不编造结果）；
//   3. 用户关闭后同一条结果不再重弹（dismiss 记住结果 id）；
//   4. 新结果（新 id）落库后可再次显示；
//   5. 已有进行中任务 / 内存结果 → 水合不覆盖；
//   6. 会话隔离：A 会话的结果不串到 B 会话。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/practice_providers.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final msId = await ManuscriptRepository(db).createManuscript(title: '测试书');
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's1', manuscriptId: Value(msId)));
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's2', manuscriptId: Value(msId)));
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> seedResult(
    String id, {
    String sessionId = 's1',
    required String result,
    required int createdAt,
  }) => db
      .into(db.trainingResults)
      .insert(
        TrainingResultsCompanion.insert(
          id: id,
          sessionId: sessionId,
          syndromeId: 'P017',
          taskType: 'rewrite',
          userContent: '学员自己写的一段改写',
          result: result,
          createdAt: Value(createdAt),
        ),
      );

  PracticeStore store() => container.read(practiceStoreProvider.notifier);

  test('1 有落库结果 → hydrate 恢复到指示器数据源', () async {
    await seedResult('r1', result: 'passed', createdAt: 100);

    await store().hydrateForSession('s1');

    expect(
      container.read(practiceStoreProvider).trainingResult,
      TrainingResult.passed,
    );
  });

  test('2 无落库结果 → 不编造（保持 null）', () async {
    await store().hydrateForSession('s1');

    expect(container.read(practiceStoreProvider).trainingResult, isNull);
  });

  test('3 关闭后同一结果不再重弹（dismiss 记住 id）', () async {
    await seedResult('r1', result: 'failed', createdAt: 100);
    await store().hydrateForSession('s1');
    expect(
      container.read(practiceStoreProvider).trainingResult,
      TrainingResult.failed,
    );

    await store().dismissTrainingResult();
    expect(container.read(practiceStoreProvider).trainingResult, isNull);

    store().resetPractice();
    await store().hydrateForSession('s1');
    expect(
      container.read(practiceStoreProvider).trainingResult,
      isNull,
      reason: '用户已关闭的那条结果重进不再弹',
    );
  });

  test('4 新结果（新 id）落库后可再次显示', () async {
    await seedResult('r1', result: 'failed', createdAt: 100);
    await store().hydrateForSession('s1');
    await store().dismissTrainingResult();

    await seedResult('r2', result: 'passed', createdAt: 200);
    store().resetPractice();
    await store().hydrateForSession('s1');

    expect(
      container.read(practiceStoreProvider).trainingResult,
      TrainingResult.passed,
    );
  });

  test('5 已有进行中任务 / 内存结果 → 水合不覆盖', () async {
    await seedResult('r1', result: 'passed', createdAt: 100);
    store().startPractice(
      const PracticeTask(taskDescription: '再写一段', taskGoal: '目标'),
    );

    await store().hydrateForSession('s1');

    expect(container.read(practiceStoreProvider).trainingResult, isNull);
    expect(container.read(practiceStoreProvider).activePracticeTask, isNotNull);
  });

  test('6 会话隔离：A 会话结果不串到 B 会话', () async {
    await seedResult('r1', sessionId: 's1', result: 'passed', createdAt: 100);

    await store().hydrateForSession('s2');

    expect(container.read(practiceStoreProvider).trainingResult, isNull);
  });
}
