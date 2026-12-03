// ─────────────────────────────────────────────────────────────
// ChapterContentStats 测试（D4 方案 2 · T-20261201-02 AC4）
//
// 覆盖：成长页「共 N 章有内容」的聚合口径 —— 跨全部作品 /
//       content.trim().isNotEmpty / 排除 status == 'archived'。
//
// 三条断言缺一即未验（§2.5②）：
//   1. 主读数 countWithContent() == 3
//   2. 三分量 总行数 5 / archived 1 / 纯空白 1
//   3. 鉴别力自证 c4 的 content.length == 7 > 0 且 trim().isEmpty == true
//      —— 证明 wordCount > 0 口径会把它算成有内容，而本实现不算。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_content_stats.dart';

AppDatabase _db() => AppDatabase.forTesting(NativeDatabase.memory());

Future<void> _seed(AppDatabase db, Iterable<ChaptersCompanion> chapters) async {
  await db.into(db.manuscripts).insert(ManuscriptsCompanion.insert(id: 'm1'));
  for (final c in chapters) {
    await db.into(db.chapters).insert(c);
  }
}

void main() {
  test('countWithContent: 排除 archived 与纯空白章节', () async {
    final db = _db();
    addTearDown(db.close);
    const blank = '   \n\t  ';
    await _seed(db, const [
      ChaptersCompanion(
        id: Value('c1'),
        manuscriptId: Value('m1'),
        content: Value('第一章正文'),
      ),
      ChaptersCompanion(
        id: Value('c2'),
        manuscriptId: Value('m1'),
        content: Value('第二章正文'),
        status: Value('complete'),
      ),
      ChaptersCompanion(
        id: Value('c3'),
        manuscriptId: Value('m1'),
        content: Value('第三章正文'),
        status: Value('revising'),
      ),
      ChaptersCompanion(
        id: Value('c4'),
        manuscriptId: Value('m1'),
        content: Value(blank),
      ),
      ChaptersCompanion(
        id: Value('c5'),
        manuscriptId: Value('m1'),
        content: Value('已归档但有正文'),
        status: Value('archived'),
      ),
    ]);

    // 断言 1（主读数）：只有 c1 / c2 / c3 计入
    expect(
      await ChapterContentStats(db).countWithContent(),
      3,
      reason: 'draft/complete/revising 三章有正文应付入；archived 与纯空白不计',
    );

    // 断言 2（三分量反证）：缺任一分量就分不清「漏算空白」与「漏算归档」
    final all = await db.select(db.chapters).get();
    expect(all.length, 5, reason: '总行数必须为 5');
    expect(
      all.where((c) => c.status == 'archived').length,
      1,
      reason: 'archived 必须恰 1 章',
    );
    expect(
      all.where((c) => c.content.trim().isEmpty).length,
      1,
      reason: 'trim 后为空必须恰 1 章（纯空白非空串）',
    );

    // 断言 3（鉴别力自证）：c4 的 length > 0 但 trim 后为空 ⇒
    // wordCount / content.isNotEmpty 口径会误算，本实现不会
    final c4 = all.firstWhere((c) => c.id == 'c4');
    expect(c4.content.length, 7, reason: r'c4 原文 7 个字符（3 空格 + \n + \t + 2 空格）');
    expect(c4.content.length, greaterThan(0), reason: '按 length>0 口径会被算成有内容');
    expect(c4.content.trim().isEmpty, isTrue, reason: '按 trim 口径不构成内容');
  });
}
