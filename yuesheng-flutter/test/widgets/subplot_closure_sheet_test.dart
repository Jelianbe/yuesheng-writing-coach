// ─────────────────────────────────────────────────────────────
// subplot_closure_sheet_test — T-20261130-03 A 案（久未回收支线清单）
//
// 三例：
//   ① 正：清单渲染观察语气 + 证据诚实（有 evidence 展示摘录 / 无则诚实缺证）
//   ② 负：「有意不收」只改会话内存，绝不写库（含 resolvedChapter）；
//      变异注入写库 ⇒ 本例必红（见 01-实现报告 负向变异档 rc）
//   ③ 架构守卫：清单复用 detectUnclosedSubplots + listSubplots + 幽灵过滤，
//      删复用改自带检测 ⇒ 本例必红
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/features/writing/subplot_closure_sheet.dart';
import 'package:writingcoach/providers/app_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SubplotFactRepository subplotRepo;
  late String manuscriptId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    subplotRepo = SubplotFactRepository(db);
    manuscriptId = await ManuscriptRepository(
      db,
    ).createManuscript(title: '支线测试稿');

    // 7 章（sortOrder 0..6）⇒ 当前章 = 6；引入章 3 / 1 均过 3 章宽限期。
    final chapterRepo = ChapterRepository(db);
    for (var order = 0; order <= 6; order++) {
      final content = order == 3
          ? '钥匙的秘密在此出现。'
          : (order == 1 ? '这一章没有相关文字。' : '正文。');
      await chapterRepo.createChapter(
        manuscriptId,
        title: '第$order章',
        content: content,
        sortOrder: order,
      );
    }

    // A：有证据（引入章正文含支线名）
    await subplotRepo.upsertSubplot(
      manuscriptId: manuscriptId,
      name: '钥匙的秘密',
      introducedChapter: 3,
      introducedChapterSortOrder: 3,
      description: '第3章埋下钥匙',
    );
    // B：无证据（引入章正文不含支线名）
    await subplotRepo.upsertSubplot(
      manuscriptId: manuscriptId,
      name: '失踪的手稿',
      introducedChapter: 1,
      introducedChapterSortOrder: 1,
      description: '手稿线',
    );
    // C：已回收 —— 不应出现在清单
    await subplotRepo.upsertSubplot(
      manuscriptId: manuscriptId,
      name: '已回收的怀表',
      introducedChapter: 1,
      introducedChapterSortOrder: 1,
      resolvedChapter: 2,
    );
  });

  tearDown(() async => db.close());

  Future<void> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(body: SubplotClosureSheet(manuscriptId: manuscriptId)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('① 清单渲染观察语气与证据诚实', (tester) async {
    await pumpSheet(tester);

    // 观察语气标题 + 按引入章升序两条，已回收不出现
    expect(find.text('久未回收的支线（2）'), findsOneWidget);
    expect(find.text('失踪的手稿'), findsOneWidget);
    expect(find.text('钥匙的秘密'), findsWidgets);
    expect(find.text('已回收的怀表'), findsNothing);

    // 检测器原文描述（复用，不复制第二套措辞）
    expect(find.text('第3章引入的支线「钥匙的秘密」至今（第6章）未回收'), findsOneWidget);
    // 证据诚实：A 有摘录；B 诚实缺证
    expect(find.text('钥匙的秘密在此出现'), findsOneWidget);
    expect(find.text('暂未找到记录证据'), findsOneWidget);

    // 无判定式文案
    for (final banned in const ['伏笔缺失', '剧情漏洞', '必须回收']) {
      expect(
        find.textContaining(banned),
        findsNothing,
        reason: '出现判定式文案：$banned',
      );
    }
    // 三个动作里本清单提供的两个，命中区 ≥48×48dp（量按钮而非 Text 字形）
    expect(find.text('确认有意不收'), findsNWidgets(2));
    expect(find.text('查看记录'), findsNWidgets(2));
    for (final label in const ['确认有意不收', '查看记录']) {
      final button = find
          .ancestor(
            of: find.text(label).first,
            matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
          )
          .first;
      final rect = tester.getRect(button);
      expect(
        rect.height,
        greaterThanOrEqualTo(48),
        reason: '$label 命中区高度不足 48dp',
      );
      expect(
        rect.width,
        greaterThanOrEqualTo(48),
        reason: '$label 命中区宽度不足 48dp',
      );
    }
  });

  testWidgets('② 有意不收只写会话内存，绝不写库', (tester) async {
    await pumpSheet(tester);

    final before = await subplotRepo.listSubplots(manuscriptId);
    expect(before.length, 3);
    expect(before.any((s) => s.resolvedChapter != null), isTrue); // 仅 C

    await tester.tap(find.text('确认有意不收').first);
    await tester.pumpAndSettle();

    // 会话态切到「有意不收」
    expect(find.text('有意不收'), findsOneWidget);
    expect(find.text('恢复为未处理'), findsOneWidget);

    // ★ 负向变异牙：若「有意不收」被写成 resolved，下面必红
    final after = await subplotRepo.listSubplots(manuscriptId);
    expect(after.length, before.length, reason: '确认动作不得新增/删除支线行');
    for (final s in after) {
      if (s.name == '已回收的怀表') continue;
      expect(
        s.resolvedChapter,
        isNull,
        reason: '「有意不收」不得写入 resolvedChapter（${s.name}）',
      );
      expect(s.resolvedAt, isNull, reason: '「有意不收」不得写入 resolvedAt（${s.name}）');
    }

    // 恢复为未处理 ⇒ 回到会话初始态，仍不写库
    await tester.tap(find.text('恢复为未处理'));
    await tester.pumpAndSettle();
    expect(find.text('未处理'), findsNWidgets(2));
    final afterRestore = await subplotRepo.listSubplots(manuscriptId);
    expect(
      afterRestore.map((s) => s.resolvedChapter).toList(),
      after.map((s) => s.resolvedChapter).toList(),
    );
  });

  test('③ 架构守卫：复用检测器与仓储，无自带阈值/排序', () {
    final sheet = File(
      'lib/features/writing/subplot_closure_sheet.dart',
    ).readAsStringSync();
    final row = File(
      'lib/features/writing/subplot_closure_row.dart',
    ).readAsStringSync();

    // 必须 import + 调用既有.detector 与仓储（删除任一复用 ⇒ 红）
    expect(
      sheet.contains("import '../../services/subplot_closure_detector.dart';"),
      isTrue,
      reason: '未 import 检测器',
    );
    expect(
      sheet.contains('detectUnclosedSubplots('),
      isTrue,
      reason: '未调用 detectUnclosedSubplots',
    );
    expect(
      sheet.contains('dropGhostIntroducedSubplots('),
      isTrue,
      reason: '未复用幽灵支线过滤',
    );
    expect(
      sheet.contains('listSubplots('),
      isTrue,
      reason: '未复用 SubplotFactRepository.listSubplots',
    );

    // 不得自带第二套阈值 / 排序（改自带检测 ⇒ 红）
    expect(
      sheet.contains('kSubplotGraceChapterCount'),
      isFalse,
      reason: '不得自带宽限阈值常量',
    );
    expect(
      RegExp(r'\.sort\(\s*\(a,\s*b\)').hasMatch(sheet),
      isFalse,
      reason: '不得自带排序（检测器已稳定排序）',
    );

    // 不写库：清单与行组件都不出现写入型仓储调用（输入投影里的
    // `resolvedChapter: s.resolvedChapter` 是只读映射，不算写入）
    for (final src in [sheet, row]) {
      expect(src.contains('upsertSubplot('), isFalse, reason: '清单不得写库');
      expect(src.contains('.into('), isFalse, reason: '清单不得 insert');
      expect(
        src.contains('SubplotFactsCompanion'),
        isFalse,
        reason: '清单不得构造写入 companion',
      );
    }
  });
}
