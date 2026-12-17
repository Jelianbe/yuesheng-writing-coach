// ─────────────────────────────────────────────────────────────
// T-20261213-07 D 方案 v2 — 设置页「对话体验」开关测试
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/features/app_settings/settings_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/quick_prompt_suggestions_enabled_provider.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/services/llm_config_storage.dart';

import '../helpers/mock_last_session_storage.dart';

class _FakeConfigStorage extends LlmConfigStorage {
  @override
  Future<LlmConfigValues?> getLlmConfig() async => null;

  @override
  Future<void> saveLlmConfig(LlmConfigValues config) async {}

  @override
  Future<void> clearLlmConfig() async {}
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async => db.close());

  Widget buildSettings() {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        lastSessionStorageProvider.overrideWithValue(
          MemoryLastSessionStorage(),
        ),
      ],
      child: MaterialApp(
        home: SettingsPage(configStorage: _FakeConfigStorage()),
      ),
    );
  }

  testWidgets('对话体验开关默认开启，点击关闭后 app_state 落 0 且回显关闭', (tester) async {
    await tester.pumpWidget(buildSettings());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('对话体验'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('显示首屏建议提示词'), findsOneWidget);
    final switchFinder = find.byKey(
      const ValueKey('setting_quick_prompt_suggestions'),
    );
    expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);

    await tester.tap(find.text('显示首屏建议提示词'));
    await tester.pumpAndSettle();

    expect(
      await AppStateRepository(db).getValue(kQuickPromptSuggestionsEnabledKey),
      '0',
    );
    expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);
  });
}
