// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryPayloadBuilder 台账归因测试（T-20261219-06 · ADR-0023）
//
// 覆盖：分块主因取计数最大码、并列按固定码序；观察命中时分块原因降 secondary；
// attemptedChunks 取真值；空 breakdown ⇒ ok。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/diagnosis_outcome.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show
        DiagnosisSummaryCardPayload,
        kObservationIssueNoMarker,
        kObservationStatusUnavailable;
import 'package:writingcoach/services/progressive_diagnosis.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/types/teaching_types.dart';

const _emptyDiagnosis = ParsedDiagnosis(
  syndromes: [],
  suggestedActions: [],
  confidence: 1,
);

SummaryObservationSnapshot _snapshot({String? issue}) =>
    SummaryObservationSnapshot(
      items: const [],
      hasData: false,
      status: kObservationStatusUnavailable,
      issue: issue,
    );

DiagnosisSummaryCardPayload _build({
  Map<String, int> failureReasons = const {},
  int attemptedChunks = 0,
  String? issue,
}) {
  const builder = DiagnosisSummaryPayloadBuilder();
  return builder.build(
    diagnosisId: 'm-test',
    diagnosis: _emptyDiagnosis,
    snapshot: _snapshot(issue: issue),
    chapterTitle: null,
    reviewed: const ReviewedCards(cards: []),
    chunkBreakdown: ChunkDiagnosisBreakdown(
      attemptedChunks: attemptedChunks,
      failureReasons: failureReasons,
    ),
  );
}

void main() {
  test('分块主因取计数最大码，其余进 secondary；failedChunks 由 Σ 回算', () {
    final payload = _build(
      failureReasons: {kChunkFailureException: 2, kChunkFailureNotesMissing: 1},
      attemptedChunks: 6,
    );
    final outcome = payload.diagnosisOutcome!;
    expect(outcome.stage, DiagnosisOutcomeStage.chunk);
    expect(outcome.reasonCode, 'chunk.$kChunkFailureException');
    expect(outcome.coverage.attemptedChunks, 6);
    // payload / coverage 的 failedChunks 均由 failureReasons 求和回算（2+1=3）。
    expect(payload.failedChunks, 3);
    expect(outcome.coverage.failedChunks, 3);
    expect(outcome.coverage.secondary, ['chunk.$kChunkFailureNotesMissing']);
  });

  test('并列时按固定码序靠前的码胜出', () {
    final payload = _build(
      failureReasons: {kChunkFailureEmptyContent: 1, kChunkFailureException: 1},
      attemptedChunks: 4,
    );
    final outcome = payload.diagnosisOutcome!;
    // empty_content 在固定序中先于 exception，计数并列 ⇒ 取 empty_content。
    expect(outcome.reasonCode, 'chunk.$kChunkFailureEmptyContent');
  });

  test('观察命中时 stage=observe，分块原因降入 secondary', () {
    final payload = _build(
      failureReasons: {kChunkFailureException: 1},
      attemptedChunks: 5,
      issue: kObservationIssueNoMarker,
    );
    final outcome = payload.diagnosisOutcome!;
    expect(outcome.stage, DiagnosisOutcomeStage.observe);
    expect(outcome.reasonCode, 'observe.$kObservationIssueNoMarker');
    expect(outcome.coverage.secondary, ['chunk.$kChunkFailureException']);
  });

  test('负向探针：四条失败码各自主导时都能成为主因，不兜底单一桶', () {
    // 原 bug：任何 failedChunks>0 一律归 chunk_json_invalid。逐码喂主导计数，
    // 主因必须随占比走；其余码进 secondary。
    const codes = [
      kChunkFailureEmptyContent,
      kChunkFailureException,
      kChunkFailureJsonInvalid,
      kChunkFailureNotesMissing,
    ];
    for (final lead in codes) {
      final reasons = {for (final c in codes) c: c == lead ? 3 : 1};
      final outcome = _build(
        failureReasons: reasons,
        attemptedChunks: 8,
      ).diagnosisOutcome!;
      expect(outcome.stage, DiagnosisOutcomeStage.chunk, reason: lead);
      expect(outcome.reasonCode, 'chunk.$lead', reason: lead);
      expect(
        outcome.coverage.secondary,
        codes.where((c) => c != lead).map((c) => 'chunk.$c').toList(),
        reason: lead,
      );
    }
  });

  test('空 breakdown ⇒ ok，attemptedChunks=0', () {
    final payload = _build();
    final outcome = payload.diagnosisOutcome!;
    expect(outcome.stage, DiagnosisOutcomeStage.ok);
    expect(outcome.reasonCode, 'ok');
    expect(outcome.coverage.attemptedChunks, 0);
    expect(outcome.coverage.secondary, isEmpty);
  });
}
