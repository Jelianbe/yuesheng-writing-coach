// ─────────────────────────────────────────────────────────────
// 空卷表 + NULL 归属章 ⇒ 页面不造卷壳（T-20261210-04 主线 · 舰长 2026-12-10 改口径）
//
// 用户现场（截图「满屏第二卷」）的设备库里 `volumes` **0 行**、`chapters` 1 行且
// `volume_id = NULL`。也就是说那个「第二卷」不可能是库里读出来的标题，只能是
// UI 给「没有归属卷的章节」临时编的壳。本用例锁两件事：
//   1. 库形状对（volumes 0 行 / volume_id NULL）；
//   2. 这个形状下页面**不出现任何「第N卷」**，章节本身平铺可见。
//
// 若此用例红 ⇒ 页面确在编卷壳，修 UI 显示；
// 若绿（页面正常）⇒ 主线证伪，改走已裁路线「createVolume 内事务 + 按 title
// 查重并复用」（不是 UNIQUE 迁移）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/features/manuscript/manuscript_detail_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/manuscript_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/utils/volume_group.dart';

import '../helpers/mock_last_session_storage.dart';

/// 任意「第 X 卷」形态的文本（页面上唯一可能出现卷名的样子）。
final RegExp _volumeTitleShape = RegExp(r'^第[0-9０-９一二三四五六七八九十百千]+卷$');

Finder _volumeTitleTexts() => find.byWidgetPredicate(
  (w) => w is Text && _volumeTitleShape.hasMatch((w.data ?? '').trim()),
);

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late String manuscriptId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        lastSessionStorageProvider.overrideWithValue(
          MemoryLastSessionStorage(),
        ),
      ],
    );
    manuscriptId = await ManuscriptRepository(
      db,
    ).createManuscript(title: '测试作品', description: '简介', genre: '奇幻');
    await container.read(manuscriptStoreProvider.notifier).loadManuscripts();
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget page() => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: ManuscriptDetailPage(
        args: ManuscriptDetailArgs(manuscriptId: manuscriptId),
      ),
    ),
  );

  testWidgets('库内 0 卷 + 1 条 NULL 归属章 ⇒ 页面不出现「第N卷」，章平铺可见', (tester) async {
    await ChapterRepository(
      db,
    ).createChapter(manuscriptId, title: '第一章：雨夜来客', content: '这是正文内容。' * 20);

    // 1) 库形状必须与用户现场一致（否则这个用例测的是另一个场景）。
    final volumes = await db.select(db.volumes).get();
    final chapters = await db.select(db.chapters).get();
    expect(volumes, isEmpty, reason: '现场 volumes 0 行');
    expect(chapters, hasLength(1));
    expect(chapters.single.volumeId, isNull, reason: '现场 volume_id = NULL');

    await tester.pumpWidget(page());
    await tester.pumpAndSettle();

    // 2) 页面不得凭空造出卷名（尤其「第二卷」）。
    expect(
      _volumeTitleTexts(),
      findsNothing,
      reason: '库里一条卷行都没有 ⇒ 出现「第N卷」就是 UI 编的壳',
    );
    expect(find.text('第二卷'), findsNothing);
    expect(find.textContaining('第二卷'), findsNothing);
    // 3) 章本身要看得见（不是把章藏起来换成一个假卷头）。
    expect(find.text('第一章：雨夜来客'), findsOneWidget);
  });

  testWidgets('纯函数：空卷表下唯一章节只产出一条「平铺段」，不产卷组', (tester) async {
    final chapter = Chapter(
      id: 'c1',
      manuscriptId: manuscriptId,
      title: '第一章',
      content: '',
      wordCount: 0,
      sortOrder: 0,
      status: 'draft',
      createdAt: 0,
      updatedAt: 0,
    );

    final sections = buildChapterSections(const [], [chapter]);

    expect(sections, hasLength(1));
    expect(sections.single.looseChapter, isNotNull, reason: '空卷表 ⇒ 只能平铺');
    expect(
      sections.single.volume,
      isNull,
      reason: '凭空捏一个 Volume 出来就是「第二卷」壳的源头',
    );
  });
}
