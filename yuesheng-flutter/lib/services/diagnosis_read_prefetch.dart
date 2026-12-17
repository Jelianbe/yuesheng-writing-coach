// ─────────────────────────────────────────────────────────────
// diagnosis_read_prefetch — 读侧预取 helper（T-20261215-02）
//
// 职责边界：
//   · 别章正文（跨章判定用）：单次 `listChapters`，排除当前章；取不到 ⇒ null，
//     跨章归属回退本章 / 设定，行为同改前。
//   · 本轮落库标记对齐表：`syndrome_id` → 症候原始条目；在提交事务之外读取，
//     latest valid 行即本轮刚落的行。三键不在本模块下标硬取，一律经
//     `syndrome_quote_marking.dart` helper 在卡片层读取。
//
// 不进提交链事务（R2）：这些都是读侧增强判据，失败静默降级，不阻断主流程。
// ─────────────────────────────────────────────────────────────

import '../contracts/reference_capability.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/session_repository.dart';

/// 别章正文列表（跨章判定用）。失败 / 取不到稿件或当前章 ⇒ null。
Future<List<String>?> otherChaptersTextFor({
  required SessionRepository sessionRepo,
  required ChapterRepository chapterRepo,
  required ReferenceCapability referenceRepo,
  required String sessionId,
}) async {
  try {
    String? chapterId;
    String? manuscriptId;

    final session = await sessionRepo.getSession(sessionId);
    final boundChapterId = session?.chapterId?.trim();
    if (boundChapterId != null && boundChapterId.isNotEmpty) {
      final chapter = await chapterRepo.getChapter(boundChapterId);
      if (chapter == null) return null;
      chapterId = chapter.id;
      manuscriptId = chapter.manuscriptId;
    } else {
      final refs = await referenceRepo.listReferences(sessionId);
      final primary = refs.isEmpty
          ? null
          : refs.firstWhere((r) => r.isPrimary == 1, orElse: () => refs.first);
      if (primary == null || primary.refType != 'chapter') return null;
      final chapter = await chapterRepo.getChapter(primary.refId);
      if (chapter == null) return null;
      chapterId = chapter.id;
      manuscriptId = chapter.manuscriptId;
    }

    final manuscript = manuscriptId.trim();
    if (manuscript.isEmpty) return null;
    final chapters = await chapterRepo.listChapters(manuscript);
    return chapters
        .where((c) => c.id != chapterId)
        .map((c) => c.content.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  } catch (_) {
    return null;
  }
}

/// 本轮落库标记对齐表（`syndrome_id` → 症候原始条目）；读失败 / 空 ⇒ null。
Future<Map<String, Map<String, dynamic>>?> markedSyndromeMap({
  required DiagnosisRepository diagnosisRepo,
  required String sessionId,
}) async {
  try {
    final latest = await diagnosisRepo.latestSyndromeMaps(sessionId);
    if (latest.isEmpty) return null;
    final map = <String, Map<String, dynamic>>{};
    for (final m in latest) {
      final sid = m['syndrome_id'] as String?;
      if (sid != null && sid.isNotEmpty) map[sid] = m;
    }
    return map.isEmpty ? null : map;
  } catch (_) {
    return null;
  }
}

/// 读侧一轮预取合并：别章正文 + 本轮标记对齐表（R-019 拆出，供摘要卡装配）。
Future<
  ({List<String>? otherChaptersText, Map<String, Map<String, dynamic>>? marked})
>
readRoundMarks({
  required SessionRepository sessionRepo,
  required ChapterRepository chapterRepo,
  required ReferenceCapability referenceRepo,
  required DiagnosisRepository diagnosisRepo,
  required String sessionId,
}) async {
  final otherChaptersText = await otherChaptersTextFor(
    sessionRepo: sessionRepo,
    chapterRepo: chapterRepo,
    referenceRepo: referenceRepo,
    sessionId: sessionId,
  );
  final marked = await markedSyndromeMap(
    diagnosisRepo: diagnosisRepo,
    sessionId: sessionId,
  );
  return (otherChaptersText: otherChaptersText, marked: marked);
}
