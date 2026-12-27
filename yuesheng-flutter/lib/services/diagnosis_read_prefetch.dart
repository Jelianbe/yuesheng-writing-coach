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

/// 会话绑定的章节 / 稿件坐标。先看 `sessions.chapter_id`，再看主引用
/// （`refType='chapter'` 取章节，`refType='manuscript'` 取稿件），最后回退
/// `sessions.manuscript_id`（书级会话但无 `session_reference` 主引用行）。
/// 取不到 ⇒ 双 null（调用方按「无数据」降级）。
///
/// 2026-12-26 抽出：跨章台账要的是**稿件 id**，别章正文要的是**章节 id + 稿件 id**。
/// 同一段解析拆成一份，避免两处各写一份、日后一处改了另一处没改。
///
/// 2026-12-27（舰长盲点轮）：书作主引用（@整本书 / 书级会话）时此前直接返回双 null
/// —— `primary.refId` 就是稿件 id，却被整条丢掉，连带跨章台账分母、跨章人物判据
/// 全失效。现改为「章节 id 仍 null，稿件 id 接住」。注意 `chapterId` 仍为 null：
/// 没有诊断章就谈不上「别章」，`_otherChaptersTextOf` 会据此返回 null（不把本章
/// 正文混进别章集合，避免引文错章）。
///
/// 2026-12-28（外发级硬伤）：真实新用户首启把整本书挂到会话后，
/// `sessions.manuscript_id` 已设但 `session_reference` 行可能缺失；此前这条
/// 兜底没读，整本书范围诊断被普通聊天接住（「我这儿还没看到你的文字」）。
/// 现补「无主引用 ⇒ 回退 `sessions.manuscript_id`」，章节范围交 launcher 按全书 1..N。
Future<({String? chapterId, String? manuscriptId})> boundChapterTargetFor({
  required SessionRepository sessionRepo,
  required ChapterRepository chapterRepo,
  required ReferenceCapability referenceRepo,
  required String sessionId,
}) async {
  try {
    final session = await sessionRepo.getSession(sessionId);
    final boundChapterId = session?.chapterId?.trim();
    if (boundChapterId != null && boundChapterId.isNotEmpty) {
      final chapter = await chapterRepo.getChapter(boundChapterId);
      if (chapter == null) return (chapterId: null, manuscriptId: null);
      return (chapterId: chapter.id, manuscriptId: chapter.manuscriptId);
    }
    final refs = await referenceRepo.listReferences(sessionId);
    final primary = refs.isEmpty
        ? null
        : refs.firstWhere((r) => r.isPrimary == 1, orElse: () => refs.first);
    String? manuscriptId;
    if (primary?.refType == 'manuscript') {
      manuscriptId = primary!.refId;
    } else if (primary?.refType == 'chapter') {
      final chapter = await chapterRepo.getChapter(primary!.refId);
      if (chapter != null) {
        return (chapterId: chapter.id, manuscriptId: chapter.manuscriptId);
      }
    }
    // 书级会话兜底：会话绑了稿件、但缺 session_reference 主引用行（新用户首启路径）。
    final boundManuscript = (session?.manuscriptId ?? '').trim();
    if (manuscriptId == null && boundManuscript.isNotEmpty) {
      manuscriptId = boundManuscript;
    }
    return (chapterId: null, manuscriptId: manuscriptId);
  } catch (_) {
    return (chapterId: null, manuscriptId: null);
  }
}

/// 别章正文列表（跨章判定用）。失败 / 取不到稿件或当前章 ⇒ null。
Future<List<String>?> otherChaptersTextFor({
  required SessionRepository sessionRepo,
  required ChapterRepository chapterRepo,
  required ReferenceCapability referenceRepo,
  required String sessionId,
}) async {
  final target = await boundChapterTargetFor(
    sessionRepo: sessionRepo,
    chapterRepo: chapterRepo,
    referenceRepo: referenceRepo,
    sessionId: sessionId,
  );
  return _otherChaptersTextOf(
    chapterId: target.chapterId,
    manuscriptId: target.manuscriptId,
    chapterRepo: chapterRepo,
  );
}

Future<List<String>?> _otherChaptersTextOf({
  required String? chapterId,
  required String? manuscriptId,
  required ChapterRepository chapterRepo,
}) async {
  try {
    final manuscript = (manuscriptId ?? '').trim();
    if (manuscript.isEmpty) return null;
    // 2026-12-27：没有「当前章」就谈不到「别章」——书级会话现在能拿到稿件 id 了，
    // 但若照旧列出全部章节，本章正文会混进别章集合，引文判定就会错章。宁可 null。
    final current = (chapterId ?? '').trim();
    if (current.isEmpty) return null;
    final chapters = await chapterRepo.listChapters(manuscript);
    return chapters
        .where((c) => c.id != current)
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

/// 一轮读侧标记（`readRoundMarks` 的返回形状；具名 typedef 只为出卡 helper 好写类型）。
typedef RoundMarks = ({
  List<String>? otherChaptersText,
  Map<String, Map<String, dynamic>>? marked,
  String? manuscriptId,
});

/// 读侧一轮预取合并：别章正文 + 本轮标记对齐表 + 稿件坐标（R-019 拆出，供摘要卡装配）。
///
/// 2026-12-26：补 `manuscriptId` —— 跨章台账按**稿件**聚合，会话已解析过一次，
/// 不再多读一遍 session。
Future<RoundMarks> readRoundMarks({
  required SessionRepository sessionRepo,
  required ChapterRepository chapterRepo,
  required ReferenceCapability referenceRepo,
  required DiagnosisRepository diagnosisRepo,
  required String sessionId,
}) async {
  final target = await boundChapterTargetFor(
    sessionRepo: sessionRepo,
    chapterRepo: chapterRepo,
    referenceRepo: referenceRepo,
    sessionId: sessionId,
  );
  final otherChaptersText = await _otherChaptersTextOf(
    chapterId: target.chapterId,
    manuscriptId: target.manuscriptId,
    chapterRepo: chapterRepo,
  );
  final marked = await markedSyndromeMap(
    diagnosisRepo: diagnosisRepo,
    sessionId: sessionId,
  );
  return (
    otherChaptersText: otherChaptersText,
    marked: marked,
    manuscriptId: target.manuscriptId,
  );
}
