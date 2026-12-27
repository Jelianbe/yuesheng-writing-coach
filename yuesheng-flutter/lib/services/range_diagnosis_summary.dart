// ─────────────────────────────────────────────────────────────
// range_diagnosis_summary — 范围诊断的累加读模型（只读，不写库、不调模型）
//
// 舰长 2026-12-27 口径：卡不是「每章一张」，而是**一张按问题累加**：
//   · 严重度取**最高**（不做加权平均，平均会稀释）；
//   · 频率 = 出现章数 / **已诊断章数**（分母不许用总章数，否则「3/3 章」是假话）；
//   · 排序 = 最高严重度降序 → 首次出现章号升序（不按发现顺序，否则后发现的
//     严重问题被压在底部）。
//
// 数据来源只有 `diagnosis_results`（同章多轮取最新一轮，与台账口径一致）
// + 章号唯一来源 `buildChapterNoMap`（ADR-C95，禁止 sortOrder+1 兜底）。
// 本文件不产生任何「这本书有系统性毛病」的新结论，只做计数、取最高、排序。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' show QueryRow, Variable;

import '../data/chapter_number.dart';
import '../data/database/database.dart';
import '../data/repositories/chapter_repository.dart';
import '../types/teaching_types.dart';
import 'cross_chapter_ledger.dart' show kCrossChapterMinChapters;
import 'diagnosis_run.dart';

/// 一个症候在一次范围诊断里的累加行。
class RangeSyndromeRow {
  final String syndromeId;
  final String name;
  final Severity severity;

  /// 出现过的展示章号（升序、去重）。
  final List<int> chapterOrders;

  /// 首次出现章那条证据（本章引文，原文摘录；没有就空）。
  final String firstEvidence;

  const RangeSyndromeRow({
    required this.syndromeId,
    required this.name,
    required this.severity,
    required this.chapterOrders,
    this.firstEvidence = '',
  });

  int get chapterCount => chapterOrders.length;

  /// 「第 3、7 章」；只出现一章就写「第 3 章」。
  String get chaptersLabel => chapterOrders.length <= 1
      ? '第 ${chapterOrders.isEmpty ? "?" : chapterOrders.first} 章'
      : '第 ${chapterOrders.join("、")} 章';

  /// 「P021 人物动机缺铺垫 · L3 · 第 3、7 章（已读 3/14 章）」
  String describe(int diagnosedChapterCount) =>
      '$syndromeId $name · ${severity.value} · $chaptersLabel'
      '（已读 $diagnosedChapterCount 章）';
}

/// 一次范围诊断的累加结果。
class RangeDiagnosisSummary {
  final String manuscriptId;
  final int diagnosedChapters;
  final int totalChapters;
  final List<RangeSyndromeRow> rows;

  const RangeDiagnosisSummary({
    required this.manuscriptId,
    required this.diagnosedChapters,
    required this.totalChapters,
    required this.rows,
  });

  bool get isComplete =>
      totalChapters > 0 && diagnosedChapters >= totalChapters;

  /// 「3/14 章」——与 `DiagnosisRun.progressLabel` 同源口径。
  String get progressLabel => '$diagnosedChapters/$totalChapters 章';

  /// 分母不足时不出「反复/系统性」类判词（沿用台账纪律，不另立常数）。
  bool get canSpeakCrossChapter =>
      diagnosedChapters >= kCrossChapterMinChapters;
}

/// 读一次范围诊断的累加行；读失败 ⇒ null（调用方按「无数据」降级，
/// 不得说成「这本书没问题」）。
Future<RangeDiagnosisSummary?> buildRangeDiagnosisSummary({
  required AppDatabase db,
  required DiagnosisRun run,
}) async {
  if (run.chapterIds.isEmpty) return null;
  try {
    final chapters = await ChapterRepository(db).listChapters(run.manuscriptId);
    if (chapters.isEmpty) return null;
    final noMap = buildChapterNoMap(chapters);
    final rows = await _loadRows(db, run.manuscriptId);
    final latest = _latestPerChapter(rows, run.chapterIds);
    return _summarize(
      manuscriptId: run.manuscriptId,
      noMap: noMap,
      latest: latest,
      total: run.totalChapters,
    );
  } catch (_) {
    return null;
  }
}

Future<List<QueryRow>> _loadRows(AppDatabase db, String manuscriptId) => db
    .customSelect(
      '''
SELECT c.id AS cid, c.sort_order AS ord, d.syndromes AS syn, d.timestamp AS ts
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

/// 同章多轮只留最新一轮（重跑一次不虚增「反复」），且只留范围内的章。
Map<String, ({int ord, List<Syndrome> syndromes})> _latestPerChapter(
  List<QueryRow> rows,
  List<String> chapterIds,
) {
  final inScope = chapterIds.toSet();
  final out = <String, ({int ord, List<Syndrome> syndromes})>{};
  final tsOf = <String, int>{};
  for (final r in rows) {
    final cid = (r.data['cid'] as String?) ?? '';
    if (!inScope.contains(cid)) continue;
    final ts = (r.data['ts'] as int?) ?? 0;
    if (out.containsKey(cid) && ts <= (tsOf[cid] ?? 0)) continue;
    tsOf[cid] = ts;
    out[cid] = (
      ord: (r.data['ord'] as int?) ?? 0,
      syndromes: _parseSyndromes((r.data['syn'] as String?) ?? '[]'),
    );
  }
  return out;
}

List<Syndrome> _parseSyndromes(String raw) {
  try {
    final list = jsonDecode(raw) as List;
    return [
      for (final e in list)
        if (e is Map) Syndrome.fromJson(Map<String, dynamic>.from(e)),
    ];
  } catch (_) {
    return const [];
  }
}

RangeDiagnosisSummary _summarize({
  required String manuscriptId,
  required Map<int, int> noMap,
  required Map<String, ({int ord, List<Syndrome> syndromes})> latest,
  required int total,
}) {
  final acc = <String, _Acc>{};
  for (final entry in latest.entries) {
    final order = displayChapterNo(noMap, entry.value.ord);
    for (final s in entry.value.syndromes) {
      final a = acc.putIfAbsent(
        s.syndromeId,
        () => _Acc(name: s.name, severity: s.severity),
      );
      a.absorb(s, order);
    }
  }
  final rows = acc.entries.map((e) => e.value.toRow(e.key)).toList()
    ..sort(_compareRows);
  return RangeDiagnosisSummary(
    manuscriptId: manuscriptId,
    diagnosedChapters: latest.length,
    totalChapters: total,
    rows: rows,
  );
}

/// 严重度降序 → 首次出现章号升序 → id 升序（稳定，不随发现顺序漂）。
int _compareRows(RangeSyndromeRow a, RangeSyndromeRow b) {
  final bySev = b.severity.index.compareTo(a.severity.index);
  if (bySev != 0) return bySev;
  final ao = a.chapterOrders.isEmpty ? 1 << 20 : a.chapterOrders.first;
  final bo = b.chapterOrders.isEmpty ? 1 << 20 : b.chapterOrders.first;
  final byOrder = ao.compareTo(bo);
  return byOrder != 0 ? byOrder : a.syndromeId.compareTo(b.syndromeId);
}

class _Acc {
  final String name;
  Severity severity;
  final Set<int> orders = {};
  String firstEvidence = '';
  int _firstOrder = 1 << 20;

  _Acc({required this.name, required this.severity});

  void absorb(Syndrome s, int? order) {
    if (s.severity.index > severity.index) severity = s.severity;
    if (order == null) return; // 章已不在列表 ⇒ 不编号（ADR-C95 裁定 2）
    orders.add(order);
    if (order < _firstOrder && s.evidence.isNotEmpty) {
      _firstOrder = order;
      firstEvidence = s.evidence.first;
    }
  }

  RangeSyndromeRow toRow(String id) => RangeSyndromeRow(
    syndromeId: id,
    name: name,
    severity: severity,
    chapterOrders: orders.toList()..sort(),
    firstEvidence: firstEvidence,
  );
}
