// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryPayloadBuilder — 摘要卡 DTO 装配
//
// 2026-12-12 G8 接线：从 DiagnosisFlowHandler 纯位移抽出，职责单一——
// 由诊断对象 / 观察快照 / 评审结果装配摘要卡 payload。条目分层计数 +
// 读侧审计计数原样透传，不在此层造判断。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 装配诊断摘要卡 payload（纯 DTO 组装，无仓储 / 无副作用）。
class DiagnosisSummaryPayloadBuilder {
  const DiagnosisSummaryPayloadBuilder();

  DiagnosisSummaryCardPayload build({
    required String diagnosisId,
    required ParsedDiagnosis diagnosis,
    required SummaryObservationSnapshot snapshot,
    required String? chapterTitle,
    required ReviewedCards reviewed,
    String? advice,
    DiscoverySectionCard? discovery,
    int failedChunks = 0,
  }) {
    final observations = snapshot.items;
    final keep = observations.where((o) => o.tier == 'keep').length;
    final watch = observations.where((o) => o.tier == 'watch').length;
    final style = observations.where((o) => o.tier == 'style').length;
    return DiagnosisSummaryCardPayload(
      conclusion: _conclusion(diagnosis),
      keepCount: keep,
      watchCount: watch,
      styleCount: style,
      diagnosisId: diagnosisId,
      syndromes: reviewed.cards,
      reviewNote: reviewed.note,
      observations: observations,
      observationStatus: snapshot.status,
      observationIssue: snapshot.issue,
      rejectedObservationCount: snapshot.rejectedCount,
      unbackedObservationCount: snapshot.unbackedCount,
      outlineSourcedCount: snapshot.outlineSourcedCount,
      crossChapterSourcedCount: snapshot.crossChapterSourcedCount,
      shortSkippedCount: snapshot.shortSkippedCount,
      advice: advice,
      chapterTitle: chapterTitle,
      discovery: discovery,
      rootCauseAnalysis: diagnosis.rootCauseAnalysis,
      feedbackSummary: diagnosis.feedbackSummary,
      nextFocus: diagnosis.nextFocus,
      failedChunks: failedChunks,
    );
  }

  /// 摘要结论句：只挑一句已有的，不新造。回退链逐字：
  /// overall.verdict → feedbackSummary → 空症候兜底 / 症候条数兜底。
  String _conclusion(ParsedDiagnosis diagnosis) {
    final verdict = diagnosis.overall?.verdict.trim() ?? '';
    if (verdict.isNotEmpty) return verdict;
    final feedback = (diagnosis.feedbackSummary ?? '').trim();
    if (feedback.isNotEmpty) return feedback;
    return diagnosis.syndromes.isEmpty
        ? '本次未发现显著问题'
        : '本轮发现 ${diagnosis.syndromes.length} 处可留意之处';
  }
}
