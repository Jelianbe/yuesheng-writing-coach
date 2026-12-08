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

import 'package:writingcoach/data/database/database.dart'
    show EditorObservationRow;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/services/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/observation_tier.dart';

/// 本轮剧情层观察快照。
///
/// [hasData] = 本轮窗口内是否有观察记录；false 即「本轮无剧情观察」（无数据），
/// 不是「本轮剧情无异常」。[items] 为归类后的观察条目（hasData=true 时仍可能
/// 为空：解析失败 / 空观察列表）。
class SummaryObservationSnapshot {
  final List<DiagnosisObservationCard> items;
  final bool hasData;

  const SummaryObservationSnapshot({
    required this.items,
    required this.hasData,
  });

  /// 无数据快照（本轮窗口内观察行为空）。
  static const SummaryObservationSnapshot absent = SummaryObservationSnapshot(
    items: [],
    hasData: false,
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
  /// 取数口径（T-20261207-11 AC6）：合并本轮窗口内**全部**观察行（不再只取
  /// 最近一条），按 `dimension + phenomenon` 去重，同键重复只留最近写入一条；
  /// 条目归类沿用三档判据透传，不产出新判断。
  Future<SummaryObservationSnapshot> readRound({
    required String sessionId,
    required String diagnosisMessageId,
  }) async {
    final repo = _observationRepo;
    if (repo == null) return SummaryObservationSnapshot.absent;

    final sinceSec = await _roundStartSec(sessionId, diagnosisMessageId);
    final rows = await repo.getObservationsSince(
      sessionId,
      sinceSec,
      limit: _windowRowLimit,
    );
    if (rows.isEmpty) return SummaryObservationSnapshot.absent;

    // §A 轮次归属：入口自动观察行与本轮诊断同 messageId；上一轮自动行携带
    // 上一轮诊断 messageId，须排除，避免下一轮窗口把它读成本轮观察（跨轮串数据）。
    final diagnosisMessageIds = await _diagnosisMessageIds(sessionId);
    final kept = rows
        .where(
          (r) =>
              r.messageId == diagnosisMessageId ||
              !diagnosisMessageIds.contains(r.messageId),
        )
        .toList();
    if (kept.isEmpty) return SummaryObservationSnapshot.absent;

    final dedup = _dedupByLatest(kept);

    return SummaryObservationSnapshot(
      hasData: true,
      items: dedup.values.toList(),
    );
  }

  /// 本轮窗口内最多合并的观察行数（本轮观察行数量级为个位数，上限留足余量）。
  static const int _windowRowLimit = 50;

  /// 按「维度 + 现象」去重（AC6）：rows 已按 timestamp DESC ⇒ 先出现即最新，
  /// 同键首次入表后不再覆盖，实现「同键留最近写入一条」。
  Map<String, DiagnosisObservationCard> _dedupByLatest(
    List<EditorObservationRow> rows,
  ) {
    final dedup = <String, DiagnosisObservationCard>{};
    for (final row in rows) {
      final observations =
          deserializeObservations(row.observations) ?? const [];
      final strengths = deserializeStrengths(row.strengths) ?? const [];
      for (final o in observations) {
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
    return dedup;
  }

  /// 去重键分隔符（维度 / 现象文本不可能出现的控制字符）。
  static const String _dedupSeparator = '\u001F';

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
