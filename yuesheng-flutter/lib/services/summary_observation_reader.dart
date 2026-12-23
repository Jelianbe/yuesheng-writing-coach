// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal：
// ignore_for_file: prefer_initializing_formals

// ─────────────────────────────────────────────────────────────
// SummaryObservationReader — 摘要卡剧情层观察「本轮对齐」取数（批 2）
//
// 对齐键：sessionId + 本轮时间窗（次选方案；首选 diagnosisId 未采用的理由
// 见施工回执 §对齐键）。
//
// 窗口口径：本轮起点 = 同 session 上一条诊断（排除本轮 messageId）的落库
// 时间戳；无上一条诊断（空历史首轮）⇒ 起点 = 本轮诊断自身落库时间戳
// （T-20261218-01：不再兜底 0，早于本轮诊断的旧「快速观察」行不得并入；
// 本轮入口观察与本轮诊断同秒落库，`>=` 保留）。历史里无本轮诊断行可锚
// （退化）⇒ 0。窗口内全部观察行合并取并集，按维度 + 现象去重
// （T-20261207-11 AC6）；上一轮入口自动行携带上一轮诊断 messageId，
// 按归属排除，不跨轮串数据。
//
// 路线约束（AC4）：不新增 LLM 调用、不改 prompt、不改判定；本类只做取数
// 与三档归类透传，不产剧情数据。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:writingcoach/data/database/database.dart'
    show EditorObservationRow;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/utils/editor_countable_fact.dart';
import 'package:writingcoach/services/evidence_in_chapter.dart';
import 'package:writingcoach/services/evidence_ref.dart';
import 'package:writingcoach/services/observation_tier.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/support_verdict.dart';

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

  /// 本轮引文归属为 `outline`（只落在设定/大纲材料里、不在本章正文）的观察条数。
  ///
  /// 与 [unbackedCount] **分列**：`outline` 不是编造，是语境错位
  /// （context displacement，外部实测 grounding 后的主流残余失败模式）；
  /// `none` 才是两处都没有。两者混成一个数会把「错位」当「编造」统计。
  final int outlineSourcedCount;

  /// 本轮引文归属为 `crossChapter`（只落在本书别章正文里、不在本章）的观察条数。
  ///
  /// T-20261215-02：单列计数，不进 [unbackedCount] / [outlineSourcedCount] /
  /// [shortSkippedCount]；跨章命中既不是本章证据，也不是设定证据。
  final int crossChapterSourcedCount;

  /// 本轮「证据全是短引文（< 4 字）」的观察条数（2026-12-11 甲案·严格版）。
  ///
  /// 与 [unbackedCount] **分列**：短引文跳过是判据口径（防单字假阳性），
  /// 不是编造。专名/招式名这类 3 字引文整组只给得出短引文时，记在这里。
  final int shortSkippedCount;

  const SummaryObservationSnapshot({
    required this.items,
    required this.hasData,
    required this.status,
    this.issue,
    this.rejectedCount = 0,
    this.unbackedCount = 0,
    this.outlineSourcedCount = 0,
    this.crossChapterSourcedCount = 0,
    this.shortSkippedCount = 0,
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
    String? outlineText,
    List<String>? otherChaptersText,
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

    final dedup = _dedupByLatest(
      kept,
      chapterText,
      outlineText,
      otherChaptersText,
    );
    final rejected = _countRejected(kept);
    return SummaryObservationSnapshot(
      hasData: true,
      items: dedup.items.values.toList(),
      status: kObservationStatusPresent,
      rejectedCount: rejected,
      unbackedCount: dedup.unbacked,
      outlineSourcedCount: dedup.outlineSourced,
      crossChapterSourcedCount: dedup.crossChapter,
      shortSkippedCount: dedup.shortSkipped,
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
    if (attempt == null || attempt.isEmpty) {
      return SummaryObservationSnapshot.absent;
    }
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
  ({
    Map<String, DiagnosisObservationCard> items,
    int unbacked,
    int outlineSourced,
    int crossChapter,
    int shortSkipped,
  })
  _dedupByLatest(
    List<EditorObservationRow> rows,
    String? chapterText,
    String? outlineText,
    List<String>? otherChaptersText,
  ) {
    final dedup = <String, DiagnosisObservationCard>{};
    final hit = <String>[];
    final support = <SupportJudgement>[];
    final tally = _GateTally();
    for (final row in rows) {
      _absorbRow(
        row,
        dedup,
        hit,
        support,
        chapterText,
        outlineText,
        otherChaptersText,
        tally,
      );
    }
    _reportEvidenceRate(
      hit,
      chapterText,
      unbacked: tally.unbacked,
      outlineSourced: tally.outlineSourced,
      crossChapter: tally.crossChapter,
      shortSkipped: tally.shortSkipped,
      support: SupportRate.of(support),
    );
    return (
      items: _applyKeepCap(dedup),
      unbacked: tally.unbacked,
      outlineSourced: tally.outlineSourced,
      crossChapter: tally.crossChapter,
      shortSkipped: tally.shortSkipped,
    );
  }

  /// 单行观察并入（R-019 拆出：_dedupByLatest 的行循环体）。
  void _absorbRow(
    EditorObservationRow row,
    Map<String, DiagnosisObservationCard> dedup,
    List<String> hit,
    List<SupportJudgement> support,
    String? chapterText,
    String? outlineText,
    List<String>? otherChaptersText,
    _GateTally tally,
  ) {
    final observations = deserializeObservations(row.observations) ?? const [];
    final strengths = deserializeStrengths(row.strengths) ?? const [];
    for (final o in observations) {
      hit.addAll(o.evidence);
      switch (_gateOf(o, chapterText, outlineText, otherChaptersText)) {
        case _Gate.rejected:
          continue;
        case _Gate.outline:
          tally.outlineSourced++;
          continue;
        case _Gate.crossChapter:
          tally.crossChapter++;
          continue;
        case _Gate.shortOnly:
          tally.shortSkipped++;
          continue;
        case _Gate.none:
          tally.unbacked++;
          continue;
        case _Gate.chapter:
          break;
      }
      final key = '${o.dimension}$_dedupSeparator${o.phenomenon}';
      if (dedup.containsKey(key)) continue;
      support.add(
        judgeSupport(
          claim: o.phenomenon,
          evidence: o.evidence,
          chapterText: chapterText,
        ),
      );
      dedup[key] = _cardOf(o, strengths);
    }
  }

  /// 一条观察 → 上屏卡片（keep 上限之前；三档归类在此定型）。
  DiagnosisObservationCard _cardOf(
    EditorObservation o,
    List<String> strengths,
  ) {
    return DiagnosisObservationCard(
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

  /// 单条观察的准入判型（`T-20261210-08` 可数闸 + 2026-12-11 来源闸）。
  ///
  /// [rejected] 现象句没有可数事实（次数 / 位置分布 / 跨章呼应）⇒ 不进剧情层、
  /// 也不进表达层，单独计入 `rejectedCount`；
  /// [outline] 引文只在设定材料里 ⇒ **不进本章剧情层**、单列计数（语境错位不是
  /// 编造，混进 `unbacked` 就是把两类病算成一个数）；
  /// [crossChapter] 引文只落在本书别章正文里 ⇒ 单列计数，不进本章剧情层，
  /// 也不计入 unbacked / outline / shortSkipped（T-20261215-02）；
  /// [none] 两处都找不到 ⇒ 无据，计 `unbacked`；
  /// [shortOnly] 组内只有短引文（< 4 字）跳过、零长命中 ⇒ 「短引文不足以支撑」，
  /// 单列计数，**不计入 [unbacked]**（2026-12-11 甲案·严格版）；
  /// [chapter] 引文可在本章正文中逐字找到 ⇒ 可进剧情层。
  /// 未给章正文（[chapterText] 空）⇒ 来源面**未测**，不过滤（不拿「没测」当「没据」）。
  _Gate _gateOf(
    EditorObservation o,
    String? chapterText,
    String? outlineText,
    List<String>? otherChaptersText,
  ) {
    if (!hasCountableFact(o.phenomenon)) return _Gate.rejected;
    if (!(chapterText?.trim().isNotEmpty ?? false)) return _Gate.chapter;
    final attribution = attributeEvidence(
      o.evidence,
      chapterText: chapterText,
      outlineText: outlineText,
      otherChaptersText: otherChaptersText,
    );
    switch (attribution.source) {
      case EvidenceSource.outline:
        return _Gate.outline;
      case EvidenceSource.crossChapter:
        return _Gate.crossChapter;
      case EvidenceSource.none:
        // 只有短引文、没有任何真 not_found ⇒ 短引文不足，不是编造。
        return attribution.unsupported == 0 && attribution.shortSkipped > 0
            ? _Gate.shortOnly
            : _Gate.none;
      case EvidenceSource.chapter:
        return _Gate.chapter;
    }
  }

  /// 命中率与支撑率都只进日志，不进 UI：面板文案是已批复的判据措辞，不经批不动。
  ///
  /// 两个数是**两件事**，日志里分列不合并：`hit` 判「引文是不是原文」
  /// （队列2），`support` 判「原文够不够撑这句结论」（队列5）。
  void _reportEvidenceRate(
    List<String> evidence,
    String? chapterText, {
    required int unbacked,
    required int outlineSourced,
    required int crossChapter,
    required int shortSkipped,
    required SupportRate support,
  }) {
    final rate = measureEvidenceHitRate(evidence, chapterText);
    debugPrint(
      '[EvidenceGate] ${rate.summary} items_unbacked=$unbacked '
      'items_outline=$outlineSourced items_cross=$crossChapter '
      'items_short=$shortSkipped | ${support.summary}',
    );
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
    // 窗口要历史（含 replaced 旧行）：replace 标行不删行后，旧轮 messageId
    // 仍在，窗口起点才是「上一条诊断」而不是 0（否则跨轮观察全被并进来）。
    final history = await diagRepo.listAllDiagnosisHistory(sessionId);
    return history.map((r) => r.messageId).toSet();
  }

  /// 本轮窗口起点：上一条诊断（排除本轮 messageId）的落库时间戳。
  ///
  /// T-20261218-01：无上一条诊断（空历史首轮）不再兜底 0——0 会把会话内
  /// 早于本轮诊断的旧「快速观察」行（非诊断 messageId）全放行进来。改取
  /// **本轮诊断自身**的落库时间戳作锚点：本轮入口观察与诊断同秒写入
  /// （`>=` 不丢），早于本轮诊断的旧行被挡在窗外。历史里找不到本轮诊断行
  /// （如夹具未落诊断行）或仓储未装配 ⇒ 0（退化为不限起点，与批 1 一致）。
  Future<int> _roundStartSec(String sessionId, String currentMessageId) async {
    final diagRepo = _diagnosisRepo;
    if (diagRepo == null) return 0;
    final history = await diagRepo.listAllDiagnosisHistory(sessionId);
    int? currentTs;
    for (final row in history) {
      if (row.messageId != currentMessageId) return row.timestamp;
      currentTs ??= row.timestamp;
    }
    return currentTs ?? 0;
  }
}

/// 单条观察的准入分型（见 `_SummaryObservationReaderState._gateOf`）。
enum _Gate { chapter, outline, crossChapter, none, shortOnly, rejected }

/// 行循环里的三类「被挡」计数（R-019 拆出：_dedupByLatest 的计数状态）。
class _GateTally {
  int unbacked = 0;
  int outlineSourced = 0;
  int crossChapter = 0;
  int shortSkipped = 0;
}
