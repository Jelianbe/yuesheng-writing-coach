// ─────────────────────────────────────────────────────────────
// s2_device_readings_test — 真机读数夹具（2026-12-20 · 舰长「都批」批次的真机补验）
//
// 为什么有这个文件：`T-20261220-01` 的两条断线处置（B-01 删 volume 入口 /
// OB-1 删 `api_config_hint_seen` 死写入）此前只有「静态入口可达性 + 单测」，
// 无真机面。本夹具把这两条放到**真机（AVD yuesheng_test / emulator-5554）**上跑一遍，
// 用设备侧的执行结果代替「我以为」。
//
// 覆盖两条读数（编号与 `.ai/reports/2026-12-20-真机补验-读数.md` 对齐）：
//   ① 写作页「引用」选择器 default 模式点卷行 → **展开卷内章节**（不是无反应的死区），
//      且**不回调 `volume`**（DB CHECK 无该值）。
//   ② 未配置 API 时 nudge **照弹**（触发策略=每次，不靠 `api_config_hint_seen` 短路），
//      且弹完**不写**该 key（OB-1 删除后的不变量）。
//
// 运行：flutter test integration_test/s2_device_readings_test.dart -d emulator-5554
// 边界：本文件**只用生产 widget + 生产判据**，不改任何 `lib/` 行为。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/volume_repository.dart';
import 'package:writingcoach/features/chat/reference_picker.dart';
import 'package:writingcoach/features/onboarding/api_config_nudge.dart';
import 'package:writingcoach/providers/app_providers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() {
    // 真机上用内存库：设备侧同样走 sqlite3_flutter_libs 的真实实现，
    // 不是 host 的 dart VM 替身。
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('读数① 点卷行 → 展开卷内章节（不产生 volume 引用）', (tester) async {
    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    final volRepo = VolumeRepository(db);

    final msId = await msRepo.createManuscript(title: '卷作品');
    final volId = await volRepo.createVolume(msId, title: '上卷');
    final chId = await chRepo.createChapter(msId, title: '首章');
    await volRepo.setChapterVolume(chId, volId);

    final gotTypes = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => ReferencePicker(
                      onSelect: (refType, refId, title) =>
                          gotTypes.add(refType),
                    ),
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('卷作品'), findsOneWidget, reason: '作品行应可见');
    await tester.tap(find.text('卷作品'));
    await tester.pumpAndSettle();
    expect(find.text('上卷'), findsOneWidget, reason: '作品行应展开出卷行');

    // 真机读数点：点「上卷」这一行
    await tester.tap(find.text('上卷'));
    await tester.pumpAndSettle();

    expect(
      gotTypes.where((t) => t == 'volume').toList(),
      isEmpty,
      reason:
          'default 模式卷不可引用（session_reference.ref_type CHECK 无 volume）'
          '⇒ 设备侧不得回调 volume',
    );
    expect(
      find.text('首章'),
      findsOneWidget,
      reason: '点卷行应等价于展开箭头（展开卷内章节），而不是点了没反应的死区',
    );
  });

  testWidgets('读数② 未配 API → nudge 照弹，且不写 api_config_hint_seen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => maybeShowApiConfigNudge(context, db),
              child: const Text('触发'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('触发'));
    await tester.pumpAndSettle();

    expect(
      find.text('还未配置 AI 服务商 API'),
      findsOneWidget,
      reason: '未配 API 时设备侧必须照弹（触发策略=每次，不靠 flag 短路）',
    );
    expect(find.text('稍后'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);

    final row = await (db.select(
      db.appStates,
    )..where((t) => t.key.equals('api_config_hint_seen'))).getSingleOrNull();
    expect(row, isNull, reason: 'OB-1 删除后：helper 对该 key 零写入（设备侧同口径）');
  });
}
