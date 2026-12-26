// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryPayloadBuilder — 摘要卡 DTO 装配
//
// 2026-12-12 G8 接线：从 DiagnosisFlowHandler 纯位移抽出，职责单一——
// 由诊断对象 / 观察快照 / 评审结果装配摘要卡 payload。条目分层计数 +
// 读侧审计计数原样透传，不在此层造判断。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/cross_chapter_character_audit.dart';
import 'package:writingcoach/services/cross_chapter_ledger.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/diagnosis_outcome.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';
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
    String? chapterText,
    ChunkDiagnosisBreakdown? chunkBreakdown,
    bool observationPending = false,
    DateTime? now,

    /// 跨章两层（2026-12-26）：调用方读库后传入，本层只透传不判断。
    CrossChapterLedger? crossChapter,
    CrossChapterCharacterAudit? crossChapterCharacters,
  }) {
    final (observations, keep, watch, style) = _tiers(snapshot);
    final outcome = _outcome(diagnosis, snapshot, chapterText, chunkBreakdown);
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
      observationPendingUntil: _pendingUntil(observationPending, snapshot, now),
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
      currentGoals: diagnosis.currentGoals,
      failedChunks: chunkBreakdown?.failedChunkCount ?? 0,
      diagnosisOutcome: outcome,
      crossChapter: crossChapter,
      crossChapterCharacters: crossChapterCharacters,
    );
  }

  /// 观察条目 + 三档计数（档位由读取器归类，这里只数，不重判）。
  static (List<DiagnosisObservationCard>, int, int, int) _tiers(
    SummaryObservationSnapshot snapshot,
  ) {
    final items = snapshot.items;
    int countOf(String tier) => items.where((o) => o.tier == tier).length;
    return (items, countOf('keep'), countOf('watch'), countOf('style'));
  }

  /// 建卡「生成中」的窗口截止（过期自动回落「暂无」，不靠定时器）。
  ///
  /// 只在快照仍 absent 时置：观察是**并发**尾任务，可能在本卡插入前就跑完并落了
  /// 行（`test/services/diagnosis_entry_observation_test.dart` AC2 复现过这条时序），
  /// 那时快照已是 unavailable/present，再标「生成中」就永远没人回填。
  static int? _pendingUntil(
    bool pending,
    SummaryObservationSnapshot snapshot,
    DateTime? now,
  ) {
    if (!pending || snapshot.status != kObservationStatusAbsent) return null;
    return (now ?? DateTime.now())
            .add(kPlotObservationPendingWindow)
            .millisecondsSinceEpoch ~/
        1000;
  }

  /// 分块失败码固定排序（并列时靠前的码胜出）；逐字取既有常量，不新造词。
  static const List<String> _kChunkReasonOrder = [
    kChunkFailureEmptyContent,
    kChunkFailureException,
    kChunkFailureJsonInvalid,
    kChunkFailureNotesMissing,
  ];

  /// 收口轮次台账（ADR-0023 §3.1/§3.4）：装配 coverage 底数 + 落地 outcome。
  DiagnosisOutcome _outcome(
    ParsedDiagnosis diagnosis,
    SummaryObservationSnapshot snapshot,
    String? chapterText,
    ChunkDiagnosisBreakdown? chunkBreakdown,
  ) {
    final issue = snapshot.issue;
    final reasons = chunkBreakdown?.failureReasons ?? const <String, int>{};
    final resolved = _resolveStage(issue: issue, reasons: reasons);
    final chapterChars = chapterText?.replaceAll(RegExp(r'\s'), '').length ?? 0;
    return DiagnosisOutcome(
      stage: resolved.stage,
      reasonCode: resolved.reasonCode,
      recoverable: true,
      coverage: DiagnosisOutcomeCoverage(
        chapterChars: chapterChars,
        attemptedChunks: chunkBreakdown?.attemptedChunks ?? 0,
        failedChunks: chunkBreakdown?.failedChunkCount ?? 0,
        syndromeCount: diagnosis.syndromes.length,
        observationIssue: issue,
        // retries 本轮无真值来源 ⇒ 不输出该键（读侧 null），不记 0。
        secondary: resolved.secondary.take(3).toList(),
      ),
    );
  }

  /// stage / reasonCode / secondary 纯解析（ADR-0023 §3.1/§3.4）：观察层深于
  /// 分块失败；分块主因取计数最大码，并列按 [_kChunkReasonOrder]，其余进 secondary。
  ({String stage, String reasonCode, List<String> secondary}) _resolveStage({
    required String? issue,
    required Map<String, int> reasons,
  }) {
    final secondary = <String>[];
    final topChunkReason = _topChunkReason(reasons);
    if (issue != null) {
      // 观察层深于分块：分块全部原因降入 secondary（含主码）。
      secondary.addAll(reasons.keys.map((r) => 'chunk.$r'));
      return (
        stage: DiagnosisOutcomeStage.observe,
        reasonCode: 'observe.$issue',
        secondary: secondary,
      );
    }
    if (topChunkReason != null) {
      secondary.addAll(
        reasons.keys.where((r) => r != topChunkReason).map((r) => 'chunk.$r'),
      );
      return (
        stage: DiagnosisOutcomeStage.chunk,
        reasonCode: 'chunk.$topChunkReason',
        secondary: secondary,
      );
    }
    return (
      stage: DiagnosisOutcomeStage.ok,
      reasonCode: 'ok',
      secondary: secondary,
    );
  }

  /// 把新一轮剧情层快照合并进既有 payload（重试「再观察一次」与异步回填共用）。
  ///
  /// 结论、症候、建议、章节名、discovery、根因、小结、下一步、练习项、台账
  /// `diagnosisOutcome` 逐字段保留；只换剧情层条目、三档计数、状态与失败分型。
  /// [forceUnavailable] 为本轮观察尝试失败：条目与四类计数清空，状态固定
  /// unavailable、分型取 [failureIssue]。
  DiagnosisSummaryCardPayload mergePlotLayer(
    DiagnosisSummaryCardPayload current,
    SummaryObservationSnapshot snapshot, {
    required bool forceUnavailable,
    String? failureIssue,
  }) {
    final keep = snapshot.items.where((o) => o.tier == 'keep').length;
    final watch = snapshot.items.where((o) => o.tier == 'watch').length;
    final style = snapshot.items.where((o) => o.tier == 'style').length;
    return DiagnosisSummaryCardPayload(
      conclusion: current.conclusion,
      keepCount: forceUnavailable ? 0 : keep,
      watchCount: forceUnavailable ? 0 : watch,
      styleCount: forceUnavailable ? 0 : style,
      diagnosisId: current.diagnosisId,
      syndromes: current.syndromes,
      observations: forceUnavailable ? const [] : snapshot.items,
      observationStatus: forceUnavailable
          ? kObservationStatusUnavailable
          : snapshot.status,
      observationIssue: forceUnavailable ? failureIssue : snapshot.issue,
      // 回填落定（成功或失败分型）⇒ 不再是「生成中」。
      observationPendingUntil: null,
      advice: current.advice,
      chapterTitle: current.chapterTitle,
      discovery: current.discovery,
      rootCauseAnalysis: current.rootCauseAnalysis,
      feedbackSummary: current.feedbackSummary,
      nextFocus: current.nextFocus,
      currentGoals: current.currentGoals,
      rejectedObservationCount: forceUnavailable ? 0 : snapshot.rejectedCount,
      unbackedObservationCount: forceUnavailable ? 0 : snapshot.unbackedCount,
      outlineSourcedCount: forceUnavailable ? 0 : snapshot.outlineSourcedCount,
      crossChapterSourcedCount: forceUnavailable
          ? 0
          : snapshot.crossChapterSourcedCount,
      shortSkippedCount: forceUnavailable ? 0 : snapshot.shortSkippedCount,
      diagnosisOutcome: current.diagnosisOutcome,
      // 2026-12-26：跨章两层与剧情层无关，回填必须原样保留（同 `diagnosisOutcome`
      // 的理由：这里是**覆盖写回**，漏一个键就等于把它抹了）。
      crossChapter: current.crossChapter,
      crossChapterCharacters: current.crossChapterCharacters,
    );
  }

  /// 主因码：计数最大者；并列按固定码序靠前；未知码兜底取计数最大者。
  static String? _topChunkReason(Map<String, int> reasons) {
    if (reasons.isEmpty) return null;
    String? best;
    var bestCount = -1;
    for (final code in _kChunkReasonOrder) {
      final count = reasons[code] ?? 0;
      if (count > bestCount) {
        bestCount = count;
        best = code;
      }
    }
    if (best == null) {
      final entries = reasons.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      best = entries.first.key;
    }
    return best;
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
