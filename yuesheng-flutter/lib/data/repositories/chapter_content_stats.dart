// 章节内容聚合 —— 成长页「共 N 章有内容」的单一数据源。
//
// 口径（D4 方案 2 裁定）：统计范围 = 跨全部作品；「有内容」= content.trim().isNotEmpty；
// 排除 status == 'archived'（与 statsForManuscripts 一致）。
//
// 不复用 statsForManuscripts：它返回的 chapterCount = 全部非 archived 章节，
// 无内容过滤（chapter_repository.dart:496），空章节会被算进去。
import '../database/database.dart';

class ChapterContentStats {
  final AppDatabase _db;
  ChapterContentStats(this._db);

  /// 跨全部作品统计非 archived 且正文 trim 后非空的章节数。
  Future<int> countWithContent() async {
    final rows =
        await (_db.selectOnly(_db.chapters)
              ..addColumns([_db.chapters.content])
              ..where(_db.chapters.status.isNotValue('archived')))
            .get();
    return rows
        .where((r) => (r.read(_db.chapters.content) ?? '').trim().isNotEmpty)
        .length;
  }
}
