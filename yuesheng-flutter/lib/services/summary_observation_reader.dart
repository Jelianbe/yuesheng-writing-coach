// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal：
// ignore_for_file: prefer_initializing_formals

// ─────────────────────────────────────────────────────────────
// SummaryObservationReader — 摘要卡剧情层观察「本轮对齐」取数（批 2）
//
// 对齐键：sessionId + 本轮时间窗（次选方案；首选 diagnosisId 未采用的理由
// 见施工回执 §对齐键）。
//
// 窗口口径：本轮起点 = 同 session 上一条诊断（排除本轮 messageId）的落库
// 时间戳；无上一条诊断 ⇒ 起点 0（会话内全部观察计入本轮）。窗口内全部观察
// 行合并取并集，按维度 + 现象去重（T-20261207-11 AC6）；上一轮入口自动行
// 携带上一轮诊断 messageId，按归属排除，不跨轮串数据。
//
// 路线约束（AC4）：不新增 LLM 调用、不改 prompt、不改判定；本类只做取数
// 与三档归类透传，不产剧情数据。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:writingcoach/data/database/database.dart'
    show EditorObservationRow;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/services/editor_validator.dart';
import 'package:writingcoach/services/evidence_in_chapter.dart';
import 'package:writingcoach/services/observation_tier.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';

/// 本轮剧情层观察快照。
///
/// [hasData] = 本轮窗口内是否有观察记录；false 即「本轮无剧情观察」（无数据），
/// 不是「本轮剧情无异常」。[items] 为归类后的观察条目（hasData=true 时仍可能
/// 为空：解析失败 / 空观察列表）。
///
/// [status] / [issue] 承载失败分型（T-20261208-06）：观察尝试失败且未落库时，
/// 本轮窗口内观察行为空，仅凭行数无法区分「没尝试」与「尝试失败」，故叠加
/// app_state 尝试标记；[status] 取值见 `kObservationStatusPresent / Absent /
/// Unavailable`，[issue] 取值见 `kObservationIssueNoMarker / Truncated / Error`。
class SummaryObservationSnapshot {
  final List<DiagnosisObservationCard> items;
  final bool hasData;
  final String status;
  final String? issue;

  /// 本轮被「可数事实」硬拦挡下的观察条数（T-20261210-08）。
  /// 审计面读数（剧情层空态显示「本章 N 条观察未通过可数校验」），不进表达层。
  final int rejectedCount;

  /// 本轮被「引文必须逐字落在本章正文里」硬拦挡下的观察条数（2026-12-11）。
  /// 无正文（未测）时恒为 0 —— 没测过就不许报「被挡了几条」。
  final int unbackedCount;

  const SummaryObservationSnapshot({
    required this.items,
    required this.hasData,
    required this.status,
    this.issue,
    this.rejectedCount = 0,
    this.unbackedCount = 0,
  });

  /// 无数据快照（本轮窗口内观察行为空）。
  static const SummaryObservationSnapshot absent = SummaryObservationSnapshot(
    items: [],
    hasData: false,
    status: kObservationStatusAbsent,
  );
}

/// 剧情层观察读取器（仓储可空：未装配 ⇒ 按无数据处理，不抛、不阻断主流程）。
class SummaryObservationReader {
  final EditorObservationRepository? _observationRepo;
  final DiagnosisRepository? _diagnosisRepo;

  const SummaryObservationReader({
    EditorObservationRepository? observationRepo,
    DiagnosisRepository? diagnosisRepo,
  }) : _observationRepo = observationRepo,
       _diagnosisRepo = diagnosisRepo;

  /// 读取本轮剧情观察快照。
  ///
  /// [sessionId] 会话；[diagnosisMessageId] 本轮诊断消息 id（用于排除本轮自身，
  /// 定位上一条诊断作为窗口起点）。
  ///
  /// [chapterText] 本轮章正文。**给了才核引文**（`evidenceInChapter`：
  /// 逐条 evidence 必须逐字落在本章正文里，任一条不中即整条不参与剧情层）；
  /// `null` / 空白 = **未测**，不过滤、只在 `debugPrint` 里报 `skipped`
  /// （「未测 ≠ 0 命中」：没原文时把条数当「有据」与当「全编」都是误读）。
  ///
  /// 取数口径（T-20261207-11 AC6）：合并本轮窗口内**全部**观察行（不再只取
  /// 最近一条），按 `dimension + phenomenon` 去重，同键重复只留最近写入一条；
  /// 条目归类沿用三档判据透传，不产出新判断。
  Future<SummaryObservationSnapshot> readRound({
    required String sessionId,
    required String diagnosisMessageId,
    String? chapterText,
  }) async {
    final repo = _observationRepo;
    if (repo == null) return SummaryObservationSnapshot.absent;

    final kept = await _rowsBelongingToRound(
      repo: repo,
      sessionId: sessionId,
      diagnosisMessageId: diagnosisMessageId,
    );
    if (kept.isEmpty) {
      return _snapshotFromAttempt(repo, sessionId, diagnosisMessageId);
    }

    final dedup = _dedupByLatest(kept, chapterText);
    final rejected = _countRejected(kept);
    return SummaryObservationSnapshot(
      hasData: true,
      items: dedup.items.values.toList(),
      status: kObservationStatusPresent,
      rejectedCount: rejected,
      unbackedCount: dedup.unbacked,
    );
  }

  /// 取本轮窗口内观察行并做轮次归属过滤（§A：排除上一轮自动观察行，防跨轮串数据）。
  Future<List<EditorObservationRow>> _rowsBelongingToRound({
    required EditorObservationRepository repo,
    required String sessionId,
    required String diagnosisMessageId,
  }) async {
    final sinceSec = await _roundStartSec(sessionId, diagnosisMessageId);
    final rows = await repo.getObservationsSince(
      sessionId,
      sinceSec,
      limit: _windowRowLimit,
    );
    final diagnosisMessageIds = await _diagnosisMessageIds(sessionId);
    return rows
        .where(
          (r) =>
              r.messageId == diagnosisMessageId ||
              !diagnosisMessageIds.contains(r.messageId),
        )
        .toList();
  }

  /// 本轮窗口无观察行：读尝试标记，失败 ⇒ unavailable+issue；未尝试 ⇒ absent。
  Future<SummaryObservationSnapshot> _snapshotFromAttempt(
    EditorObservationRepository repo,
    String sessionId,
    String diagnosisMessageId,
  ) async {
    final attempt = await repo.getObservationAttempt(
      sessionId,
      diagnosisMessageId,
    );
    if (attempt == null || attempt.isEmpty)
      return SummaryObservationSnapshot.absent;
    return SummaryObservationSnapshot(
      items: const [],
      hasData: false,
      status: kObservationStatusUnavailable,
      issue: attempt,
    );
  }

  /// 本轮窗口内最多合并的观察行数（本轮观察行数量级为个位数，上限留足余量）。
  static const int _windowRowLimit = 50;

  /// 按「维度 + 现象」去重（AC6）：rows 已按 timestamp DESC ⇒ 先出现即最新，
  /// 同键首次入表后不再覆盖，实现「同键留最近写入一条」。
  ///
  /// 2026-12-10（`T-20261207-13` AC3）：去重后追加**keep 条数上限**（U3 口径），
  /// 见 [_applyKeepCap]。
  ({Map<String, DiagnosisObservationCard> items, int unbacked}) _dedupByLatest(
    List<EditorObservationRow> rows,
    String? chapterText,
  ) {
    final dedup = <String, DiagnosisObservationCard>{};
    final hit = <String>[];
    var unbacked = 0;
    for (final row in rows) {
      final observations =
          deserializeObservations(row.observations) ?? const [];
      final strengths = deserializeStrengths(row.strengths) ?? const [];
      for (final o in observations) {
        hit.addAll(o.evidence);
        // 剧情层判据硬门槛（T-20261210-08）：现象句必须带可数事实
        // （次数 / 位置分布 / 跨章呼应），否则不进剧情层、也不进表达层。
        // 被挡下的条数单独计入 rejectedCount，供空态文案与审计面读数。
        if (!hasCountableFact(o.phenomenon)) {
          continue;
        }
        // 剧情层判据硬门槛（2026-12-11 · 共享判据）：evidence 必须逐字落在
        // 本章正文里。给了章正文才核；无原文 = 未测，不过滤（见 readRound）。
        if ((chapterText?.trim().isNotEmpty ?? false) &&
            !_evidenceBacked(o.evidence, chapterText)) {
          unbacked++;
          continue;
        }
        final key = '${o.dimension}$_dedupSeparator${o.phenomenon}';
        if (dedup.containsKey(key)) continue;
        dedup[key] = DiagnosisObservationCard(
          dimension: o.dimension,
          dimensionName: o.dimensionName,
          phenomenon: o.phenomenon,
          evidence: o.evidence,
          readerImpact: o.readerImpact,
          tier: observationTierCode(classifyObservationTier(o, strengths)),
          intentAlignment: o.intentAlignment,
          visibility: o.observationVisibility,
        );
      }
    }
    _reportEvidenceRate(hit, chapterText, unbacked: unbacked);
    return (items: _applyKeepCap(dedup), unbacked: unbacked);
  }

  /// 一条观察的 evidence 是否**全部**有据（空列表 ⇒ 无据）。
  ///
  /// 要求逐条命中而不是「有一条命中就算」：一条真、一条编，读者看到的是
  /// 「有引文的观察」，编的那条会被当真读 —— 那正是这次要根除的病。
  bool _evidenceBacked(List<String> evidence, String? chapterText) {
    if (evidence.isEmpty) return false;
    for (final e in evidence) {
      if (!evidenceInChapter(e, chapterText)) return false;
    }
    return true;
  }

  /// 命中率只进日志，不进 UI：面板文案是已批复的判据措辞，不经批不动。
  void _reportEvidenceRate(
    List<String> evidence,
    String? chapterText, {
    required int unbacked,
  }) {
    final rate = measureEvidenceHitRate(evidence, chapterText);
    debugPrint('[EvidenceGate] ${rate.summary} items_unbacked=$unbacked');
  }

  /// keep 档展示上限（「只展示前 2 条」的硬顶，`T-20261207-13` U3 口径）。
  static const int _keepDisplayMax = 2;

  /// keep 条数上限（`T-20261207-13` AC3 · U3 口径）：
  /// `keep 条数 ≤ 观察条数 1/3`，且不超过 [_keepDisplayMax] 条；
  /// 超限的 keep 条目**降回 style**（不丢条目、不隐藏，只是换个组）。
  ///
  /// 为什么要有：keep 档若无限量，模型每轮都能「夸一遍」⇒ 值得保留变噪声
  /// （踩 ADR-0003 V3 被否的老坑）。上限按观察条数比例给，空档期不会凭空冒出 keep。
  /// 观察条数 < 3 时 `n ~/ 3 == 0` ⇒ 本轮无 keep（这是口径的直接后果，
  /// 用例 `summary_observation_reader_test` 里有一条专门钉住它）。
  Map<String, DiagnosisObservationCard> _applyKeepCap(
    Map<String, DiagnosisObservationCard> dedup,
  ) {
    final rawCap = dedup.length ~/ 3;
    final keepCap = rawCap > _keepDisplayMax ? _keepDisplayMax : rawCap;
    var kept = 0;
    // Map 迭代序 = 插入序（先出现即最新）⇒「前 2 条」即先出现的 2 条。
    for (final entry in dedup.entries.toList()) {
      final card = entry.value;
      if (card.tier != observationTierCode(ObservationTier.keep)) continue;
      if (kept < keepCap) {
        kept++;
        continue;
      }
      dedup[entry.key] = card.copyWith(
        tier: observationTierCode(ObservationTier.style),
      );
    }
    return dedup;
  }

  /// 去重键分隔符（维度 / 现象文本不可能出现的控制字符）。
  static const String _dedupSeparator = '\u001F';

  /// 本轮被可数事实硬拦挡下的观察条数（只统计被挡的，去重前口径）。
  int _countRejected(List<EditorObservationRow> rows) {
    var rejected = 0;
    for (final row in rows) {
      final observations =
          deserializeObservations(row.observations) ?? const [];
      for (final o in observations) {
        if (!hasCountableFact(o.phenomenon)) rejected++;
      }
    }
    return rejected;
  }

  /// 会话内全部诊断消息 id 集合（用于排除上一轮自动观察行）。
  Future<Set<String>> _diagnosisMessageIds(String sessionId) async {
    final diagRepo = _diagnosisRepo;
    if (diagRepo == null) return const {};
    final history = await diagRepo.listDiagnosisHistory(sessionId);
    return history.map((r) => r.messageId).toSet();
  }

  /// 本轮窗口起点：上一条诊断（排除本轮 messageId）的落库时间戳；
  /// 无上一条 ⇒ 0。诊断仓储未装配 ⇒ 0（退化为不限起点，与批 1 取数口径一致）。
  Future<int> _roundStartSec(String sessionId, String currentMessageId) async {
    final diagRepo = _diagnosisRepo;
    if (diagRepo == null) return 0;
    final history = await diagRepo.listDiagnosisHistory(sessionId);
    for (final row in history) {
      if (row.messageId != currentMessageId) return row.timestamp;
    }
    return 0;
  }
}
