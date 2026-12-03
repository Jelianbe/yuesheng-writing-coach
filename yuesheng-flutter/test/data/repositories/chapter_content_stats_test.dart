import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_content_stats.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/growth_providers.dart';

/// 纯空白、非空串（7 字符，trim 后为空）。
/// 它只用来把「trim 口径」与「非空串 / wordCount 口径」分开；
/// **它的字符数不是判据**，不写进任何断言（写了就是读夹具，不是测实现）。
const _kBlank = '   \n\t  ';

AppDatabase _newDb() => AppDatabase.forTesting(NativeDatabase.memory());

/// 两篇作品 5 章。每章各承担一个变异的红驱动，缺一则对应变异失去鉴别力：
///   a3（m1 · 纯空白）   → 去 trim / 换 wordCount>0 时会多算它
///   b3（m2 · archived） → 去 archived 过滤时会多算它
///   b1（m2 · 有正文）   → 统计收窄到「当前作品」时会少算它（跨全部作品口径）
Future<void> _seed(AppDatabase db) async {
  await db.into(db.manuscripts).insert(ManuscriptsCompanion.insert(id: 'm1'));
  await db.into(db.manuscripts).insert(ManuscriptsCompanion.insert(id: 'm2'));

  Future<void> add(String id, String ms, String status, String content) => db
      .into(db.chapters)
      .insert(
        ChaptersCompanion.insert(
          id: id,
          manuscriptId: ms,
          title: Value(id),
          content: Value(content),
          // 与生产写入同口径（chapter_repository.dart:64 / :102）。
          // 不填 = 默认 0，会让 `wordCount > 0` 口径读出 0 而非 4，
          // 使该口径的反证归因不了。
          wordCount: Value(content.length),
          status: Value(status),
        ),
      );

  await add('a1', 'm1', 'draft', '第一章正文');
  await add('a2', 'm1', 'complete', '第二章正文');
  await add('a3', 'm1', 'draft', _kBlank);
  await add('b1', 'm2', 'revising', '第三章正文');
  await add('b3', 'm2', 'archived', '已归档但有正文');
}

void main() {
  // ── 第 1 例（仓库层）：口径正确性 ──────────────────────────
  test('countWithContent: 排除 archived 与纯空白章节', () async {
    final db = _newDb();
    addTearDown(db.close);
    await _seed(db);

    // 断言 1（主读数）—— 本文件唯一的仓库层判据。四个方向实测的红：
    //   去 trim         ⇒ Actual <4>（a3 被算进）
    //   去 archived     ⇒ Actual <4>（b3 被算进）
    //   换 wordCount>0  ⇒ Actual <4>（a3 被算进）
    //   收窄到 m1       ⇒ Actual <2>（b1 漏掉）
    expect(
      await ChapterContentStats(db).countWithContent(),
      3,
      reason:
          'm1 的 a1/a2 + m2 的 b1 计入；a3 纯空白与 b3 archived 不计。'
          '只算单作品会得 2，不排除空白/归档会得 4',
    );

    // 断言 2（夹具守卫，**不是判据**）：它只读夹具本身，实测对下面五个变异
    // 全部保持绿。存在的唯一意义 = 后来人改 _seed 时先把这里顶红，避免主读数
    // 的期望值 3 在不声不响中换了含义。若嫌其为装饰，整块连同本注释一并删掉，
    // 判据不减（主读数已足以覆盖四个变异）。
    final all = await db.select(db.chapters).get();
    expect(all.length, 5, reason: '夹具守卫：总行数 5（跨两作品）');
    expect(
      all.where((c) => c.status == 'archived').length,
      1,
      reason: '夹具守卫：archived 恰 1 章 —— 去掉它，M2（漏 archived 过滤）就没人守',
    );
    expect(
      all.where((c) => c.content.trim().isEmpty).length,
      1,
      reason: '夹具守卫：trim 后为空恰 1 章 —— 去掉它，M1（漏 trim）就没人守',
    );
    expect(
      all.where((c) => c.wordCount > 0 && c.status != 'archived').length,
      4,
      reason:
          '夹具守卫：wordCount>0 口径应得 4（≠ 主读数的 3）—— 这条守住'
          '「_seed 必须按 content.length 填 wordCount」；一旦有人删掉 wordCount 赋值，'
          '它先红，提示 M1b（换 wordCount 口径）的归因已失效',
    );
  });

  // ── 第 2 例（provider 层）：值必须真的送到 state ───────────
  test('provider: loadGrowthData 把 countWithContent() 送进 state', () async {
    final db = _newDb();
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    await _seed(db);

    await container.read(growthStoreProvider.notifier).loadGrowthData();

    // 断言 3（provider 层判据）。红驱动：删 growth_providers.dart 里
    // `contentChapterCount: contentChapterCount,` 这一行（全量重建漏赋）
    // ⇒ Actual <0>。第 1 例对此零敏感（它不经过 provider）。
    expect(
      container.read(growthStoreProvider).contentChapterCount,
      3,
      reason:
          'provider 必须把仓库读数送进 GrowthState；'
          '整行漏赋值（静默 0）只有此条能红',
    );
  });
}
