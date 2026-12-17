// ─────────────────────────────────────────────────────────────
// quick_prompt_suggestions_enabled_provider_test — 首屏建议提示词开关
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/quick_prompt_suggestions_enabled_provider.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  QuickPromptSuggestionsEnabledNotifier notifier() =>
      container.read(quickPromptSuggestionsEnabledProvider.notifier);

  test('#1 默认开启（未水合/无记录都视为 true）', () async {
    expect(container.read(quickPromptSuggestionsEnabledProvider), isTrue);
    await notifier().hydrate();
    expect(container.read(quickPromptSuggestionsEnabledProvider), isTrue);
  });

  test('#2 setEnabled(false) 落 app_state 为 0 且返回 true', () async {
    final ok = await notifier().setEnabled(false);
    expect(ok, isTrue);
    expect(container.read(quickPromptSuggestionsEnabledProvider), isFalse);
    expect(
      await AppStateRepository(db).getValue(kQuickPromptSuggestionsEnabledKey),
      '0',
    );
  });

  test('#3 新容器 hydrate 读回已存 false', () async {
    await notifier().setEnabled(false);
    final fresh = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(fresh.dispose);
    await fresh.read(quickPromptSuggestionsEnabledProvider.notifier).hydrate();
    expect(fresh.read(quickPromptSuggestionsEnabledProvider), isFalse);
  });

  test('#4 hydrate 幂等：二次调用不覆盖后改的值', () async {
    await notifier().hydrate();
    await notifier().setEnabled(false);
    await notifier().hydrate();
    expect(container.read(quickPromptSuggestionsEnabledProvider), isFalse);
  });
}
