// ─────────────────────────────────────────────────────────────
// cross_chapter_ledger_reader — 从库读出一本书的跨章台账（读侧增强）
//
// 只读、不写库、不调模型。失败 / 取不到稿件 ⇒ null（调用方按「无数据」降级，
// 不得把 null 说成「这本书没问题」）。
//
// 口径：
//   · 只认 `target_ref_type='chapter'` 且 `status != 'replaced'` 的诊断行
//     （replace 口径见 `diagnosis_repository.commitDiagnosis` 头注释）；
//   · 同章多轮由 [latestRunPerChapter] 取最新一轮收口，这里不预筛 timestamp；
//   · 章节序号取 `chapters.sort_order`，章名取 `chapters.title`（空名只按序号说）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show Variable;

import '../data/database/database.dart';
import 'cross_chapter_ledger.dart';

/// 读一本书（[manuscriptId]）的跨章台账；[manuscriptId] 为空或读失败 ⇒ null。
Future<CrossChapterLedger?> readCrossChapterLedger({
  required AppDatabase db,
  required String manuscriptId,
}) async {
  final mid = manuscriptId.trim();
  if (mid.isEmpty) return null;
  try {
    final rows = await db
        .customSelect(
          '''
SELECT c.id AS cid, c.sort_order AS ord, c.title AS title,
       d.syndromes AS syn, d.timestamp AS ts
FROM diagnosis_results d
JOIN chapters c ON c.id = d.target_ref_id
WHERE c.manuscript_id = ?1
  AND d.target_ref_type = 'chapter'
  AND d.status != 'replaced'
''',
          variables: [Variable.withString(mid)],
        )
        .get();
    if (rows.isEmpty) return null;

    final runs = <ChapterDiagnosisRun>[];
    for (final r in rows) {
      final cid = (r.data['cid'] as String?)?.trim() ?? '';
      if (cid.isEmpty) continue;
      runs.add(
        ChapterDiagnosisRun(
          chapterId: cid,
          chapterOrder: (r.data['ord'] as int?) ?? 0,
          chapterTitle: (r.data['title'] as String?) ?? '',
          syndromeIds: _syndromeIdsOf((r.data['syn'] as String?) ?? '[]'),
          timestamp: (r.data['ts'] as int?) ?? 0,
        ),
      );
    }
    if (runs.isEmpty) return null;
    return buildCrossChapterLedger(runs);
  } catch (_) {
    return null;
  }
}

/// 宽容解析 `syndromes` JSON：整体坏 ⇒ 空集（不抛）；单条缺 `syndrome_id`
/// 或非字符串 ⇒ 跳过该条，不丢整轮。
Set<String> _syndromeIdsOf(String raw) {
  final out = <String>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return out;
    for (final e in decoded) {
      if (e is! Map) continue;
      final id = e['syndrome_id'];
      if (id is String && id.trim().isNotEmpty) out.add(id.trim());
    }
  } catch (_) {
    return out;
  }
  return out;
}
