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
//   · **章号取展示号**（`第N章` 的 N）：唯一来源是 `buildChapterNoMap`（章节在
//     作品当前列表中的序位 + 1，ADR-C95）。**禁止** `sortOrder + 1` 兜底 ——
//     `sort_order` 是 0 基身份键，删过首章 / 交换过顺序的稿会给出错号
//     （2026-12-26 真机首版就撞了：三章显示成「第 0、1、2 章」）；
//   · 章已不在当前列表（回收站 / 已删）⇒ 该行**跳过**（ADR-C95 裁定 2：
//     解析失败即隐藏，不编造一个号）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show QueryRow, Variable;

import '../data/chapter_number.dart';
import '../data/database/database.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/character_fact_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import 'character_identity.dart';
import 'conflict_detector.dart' show CharacterFactInput, isActiveAssertion;
import 'cross_chapter_character_audit.dart';
import 'cross_chapter_ledger.dart';

/// 仓储入口（一次读库不用写四行，R-019）：`_diagnosisRepo.crossChapterOf(mid)`。
extension CrossChapterLedgerOnRepo on DiagnosisRepository {
  Future<CrossChapterLedger?> crossChapterOf(String? manuscriptId) =>
      readCrossChapterLedger(db: db, manuscriptId: manuscriptId);

  /// 一次拿两层（跨章症候 + 人物跨章取值），出卡处一行调用。
  Future<({CrossChapterLedger? symptoms, CrossChapterCharacterAudit? chars})>
  crossChapterPairOf(String? manuscriptId) async => (
    symptoms: await crossChapterOf(manuscriptId),
    chars: await crossChapterCharactersOf(manuscriptId),
  );
}

/// 读一本书的人物跨章审计（`character_fact.assertions` 按章对齐）。
///
/// 只读、不写库、不调模型。稿件为空 / 章数不足 / 无 confirmed 断言 / 读失败 ⇒ null
/// （调用方按「无数据」降级，不得说成「人物一致」）。
Future<CrossChapterCharacterAudit?> readCrossChapterCharacterAudit({
  required AppDatabase db,
  required String? manuscriptId,
}) async {
  final mid = (manuscriptId ?? '').trim();
  if (mid.isEmpty) return null;
  try {
    final chapters = await ChapterRepository(db).listChapters(mid);
    if (chapters.length < kCrossChapterMinChapters) return null;
    final facts = await CharacterFactRepository(db).listCharacters(mid);
    if (facts.isEmpty) return null;
    final noMap = buildChapterNoMap(chapters);
    return buildCrossChapterCharacterAudit(
      totalChapters: chapters.length,
      claims: _claimsOf(groupByIdentity(facts), noMap),
    );
  } catch (_) {
    return null;
  }
}

/// 断言 → 平铺 (人物, 属性, 展示章号, 值)；无身份 / 章已不在列表 ⇒ 跳过（不猜号）。
Iterable<CharacterChapterClaim> _claimsOf(
  List<CharacterFactInput> characters,
  Map<int, int> noMap,
) sync* {
  for (final c in characters) {
    for (final a in c.assertions) {
      if (!isActiveAssertion(a) || a.modality != 'narrator') continue;
      final order = displayChapterNo(noMap, a.chapterSortOrder);
      if (order == null) continue;
      yield (
        name: c.name,
        attribute: a.attribute,
        chapterOrder: order,
        value: a.value,
      );
    }
  }
}

/// 读一本书的人物跨章审计的仓储入口：`_diagnosisRepo.crossChapterCharactersOf(mid)`。
extension CrossChapterCharacterOnRepo on DiagnosisRepository {
  Future<CrossChapterCharacterAudit?> crossChapterCharactersOf(
    String? manuscriptId,
  ) => readCrossChapterCharacterAudit(db: db, manuscriptId: manuscriptId);
}

/// 读一本书（[manuscriptId]）的跨章台账；稿件为空 / 读失败 ⇒ null。
Future<CrossChapterLedger?> readCrossChapterLedger({
  required AppDatabase db,
  required String? manuscriptId,
}) async {
  final mid = (manuscriptId ?? '').trim();
  if (mid.isEmpty) return null;
  try {
    // 章号映射：与 UI 平铺顺序同源（排除回收站、按 sort_order 升序）。
    final chapters = await ChapterRepository(db).listChapters(mid);
    if (chapters.isEmpty) return null;
    final runs = _runsOf(buildChapterNoMap(chapters), await _rowsOf(db, mid));
    return runs.isEmpty ? null : buildCrossChapterLedger(runs);
  } catch (_) {
    return null;
  }
}

Future<List<QueryRow>> _rowsOf(AppDatabase db, String manuscriptId) => db
    .customSelect(
      '''
SELECT c.id AS cid, c.sort_order AS ord, c.title AS title,
       d.syndromes AS syn, d.timestamp AS ts
FROM diagnosis_results d
JOIN chapters c ON c.id = d.target_ref_id
WHERE c.manuscript_id = ?1
  AND c.status != 'archived'
  AND d.target_ref_type = 'chapter'
  AND d.status != 'replaced'
''',
      variables: [Variable.withString(manuscriptId)],
    )
    .get();

/// 诊断行 → 每章一轮（章号取展示号；章已不在列表 ⇒ 跳过，不编造）。
List<ChapterDiagnosisRun> _runsOf(Map<int, int> noMap, List<QueryRow> rows) {
  final runs = <ChapterDiagnosisRun>[];
  for (final r in rows) {
    final cid = (r.data['cid'] as String?)?.trim() ?? '';
    final displayNo = displayChapterNo(noMap, r.data['ord'] as int?);
    if (cid.isEmpty || displayNo == null) continue; // ADR-C95 裁定 2
    runs.add(
      ChapterDiagnosisRun(
        chapterId: cid,
        chapterOrder: displayNo,
        chapterTitle: (r.data['title'] as String?) ?? '',
        syndromeIds: _syndromeIdsOf((r.data['syn'] as String?) ?? '[]'),
        timestamp: (r.data['ts'] as int?) ?? 0,
      ),
    );
  }
  return runs;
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
