// ─────────────────────────────────────────────────────────────
// diagnosis_summary_payload_assembler — 摘要卡 DTO 构造函数装配（真分解）
//
// 从 DiagnosisSummaryPayloadBuilder.build 抽出的纯 DTO 装配层：
// 只把已算好的分层计数 / 结论 / outcome 落进 DiagnosisSummaryCardPayload，
// 不 import 宿主、不造判断、不持有仓储。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/cross_chapter_character_audit.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart'
    show ReviewedCards;
import 'package:writingcoach/services/diagnosis_outcome.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 装配诊断摘要卡 payload（纯 DTO 组装，无仓储 / 无副作用）。
DiagnosisSummaryCardPayload assembleSummaryCardPayload({
  required String diagnosisId,
  required ParsedDiagnosis diagnosis,
  required SummaryObservationSnapshot snapshot,
  required DiagnosisOutcome outcome,
  required List<DiagnosisObservationCard> observations,
  required int keepCount,
  required int watchCount,
  required int styleCount,
  required int? observationPendingUntil,
  required String conclusion,
  required int outlineSourcedCount,
  required String? chapterTitle,
  required ReviewedCards reviewed,
  String? advice,
  DiscoverySectionCard? discovery,
  ChunkDiagnosisBreakdown? chunkBreakdown,
  CrossChapterLedger? crossChapter,
  CrossChapterCharacterAudit? crossChapterCharacters,
}) {
  return DiagnosisSummaryCardPayload(
    conclusion: conclusion,
    keepCount: keepCount,
    watchCount: watchCount,
    styleCount: styleCount,
    diagnosisId: diagnosisId,
    syndromes: reviewed.cards,
    reviewNote: reviewed.note,
    observations: observations,
    observationStatus: snapshot.status,
    observationIssue: snapshot.issue,
    observationPendingUntil: observationPendingUntil,
    rejectedObservationCount: snapshot.rejectedCount,
    unbackedObservationCount: snapshot.unbackedCount,
    outlineSourcedCount: outlineSourcedCount,
    crossChapterSourcedCount: snapshot.crossChapterSourcedCount,
    shortSkippedCount: snapshot.shortSkippedCount,
    advice: advice,
    chapterTitle: chapterTitle,
    discovery: discovery,
    rootCauseAnalysis: diagnosis.rootCauseAnalysis,
    feedbackSummary: diagnosis.feedbackSummary,
    nextFocus: diagnosis.nextFocus,
    currentGoals: diagnosis.currentGoals,
    failedChunks: chunkBreakdown?.failedChunkCount ?? 0,
    diagnosisOutcome: outcome,
    crossChapter: crossChapter,
    crossChapterCharacters: crossChapterCharacters,
  );
}
