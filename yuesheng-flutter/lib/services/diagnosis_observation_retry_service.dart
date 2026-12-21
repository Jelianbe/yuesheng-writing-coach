// ─────────────────────────────────────────────────────────────
// DiagnosisObservationRetryService — 摘要卡「再观察一次」编排（T-20261208-06）
//
// 职责边界：
//   · 只跑入口轻观察（复用 DiagnosisEntryObservationService）并把刷新后的
//     摘要卡内容写回同一条 diagnosis_summary 消息；不写聊天消息、不走教师流。
//   · 不碰 message_list / dispatcher / flow handler：依赖全部由卡片侧经
//     Riverpod container 注入（R-019：超限文件等行替换，不加参数链）。
//   · 原文解析不到 ⇒ 明确返回失败原因（不静默）；网络/解析异常同样上抛给
//     卡片侧做 SnackBar / 原地错误条。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_service.dart';
import 'package:writingcoach/services/diagnosis_source.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/services/diagnosis_outline_material.dart';
import 'package:writingcoach/services/diagnosis_read_prefetch.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';

/// 重试结果（测试可断言口径）。
///
/// [refreshed] = 已重跑观察并把新摘要内容写回消息行；[payload] = 刷新后的
/// 摘要卡 DTO；[issue] = 本次重跑失败分型（null = 成功）。
class ObservationRetryResult {
  final bool refreshed;
  final DiagnosisSummaryCardPayload? payload;
  final String? issue;

  const ObservationRetryResult({
    required this.refreshed,
    this.payload,
    this.issue,
  });
}

/// 「再观察一次」依赖包（卡片侧从 container 解析后注入，便于测试 override）。
class ObservationRetryDependencies {
  final SessionRepository sessionRepo;
  final DiagnosisRepository diagnosisRepo;
  final EditorObservationRepository observationRepo;
  final ReferenceRepository referenceRepo;
  final ChapterRepository chapterRepo;
  final LlmClient llmClient;

  /// 设定/大纲仓储（可空）：给了才拼 outlineText，未注入 ⇒ 该来源「未测」。
  final OutlineRepository? outlineRepo;

  const ObservationRetryDependencies({
    required this.sessionRepo,
    required this.diagnosisRepo,
    required this.observationRepo,
    required this.referenceRepo,
    required this.chapterRepo,
    required this.llmClient,
    this.outlineRepo,
  });
}

class DiagnosisObservationRetryService {
  final ObservationRetryDependencies _deps;

  DiagnosisObservationRetryService(this._deps);

  /// 重跑本轮观察并刷新摘要卡内容（R-019：主体拆到 _retryRound）。
  ///
  /// 两个 id 必须分开（T-20261209-07）：
  ///   · [summaryMessageId] = 摘要卡消息自身 id，唯一用于覆盖写回卡片行；
  ///   · [diagnosisMessageId] = 本轮诊断消息 id（payload.diagnosisId），观察行 /
  ///     失败尝试标记 / reader 对齐键都挂它，与首轮入口观察同键。
  /// 二者旧实现混用为同一个 id，导致重试覆盖写落到主诊断消息、摘要卡行不刷新。
  /// [diagnosisMessageId] 缺省回退 [summaryMessageId]，兼容两 id 同值的既有调用。
  Future<ObservationRetryResult> retryOnce({
    required String summaryMessageId,
    required DiagnosisSummaryCardPayload current,
    String? diagnosisMessageId,
  }) async {
    final message = await _deps.sessionRepo.getMessage(summaryMessageId);
    if (message == null) return _retryFailure();
    final source = await resolveObservationSource(message.sessionId);
    if (source == null) return _retryFailure();
    final diagnosisId = diagnosisMessageId?.trim().isNotEmpty == true
        ? diagnosisMessageId!.trim()
        : summaryMessageId;
    return _retryRound(
      sessionId: message.sessionId,
      summaryMessageId: summaryMessageId,
      diagnosisMessageId: diagnosisId,
      materialText: source.text,
      current: current,
    );
  }

  static ObservationRetryResult _retryFailure() => const ObservationRetryResult(
    refreshed: false,
    issue: kObservationIssueError,
  );

  /// 跑一轮观察 + 回读快照 + 覆盖写摘要行（R-019 拆出）。
  Future<ObservationRetryResult> _retryRound({
    required String sessionId,
    required String summaryMessageId,
    required String diagnosisMessageId,
    required String materialText,
    required DiagnosisSummaryCardPayload current,
  }) async {
    final outcome =
        await DiagnosisEntryObservationService(
          llmClient: _deps.llmClient,
          observationRepo: _deps.observationRepo,
        ).runOnce(
          sessionId: sessionId,
          messageId: diagnosisMessageId,
          materialText: materialText,
          // 重试即显式重跑：旁路「同 messageId 已有观察即短路」的 AC3 查表，
          // 强制再调一轮模型；落库仍挂原 diagnosisMessageId（真实消息行，外键成立）。
          forceRerun: true,
        );

    final snapshot = await _readSnapshot(
      sessionId,
      diagnosisMessageId,
      materialText,
    );

    // 本轮失败（outcome.issue != null）：旧观察行属于上一轮，不得冒充本轮——
    // 状态置 unavailable、条目清空、计数归零；成功才沿用本轮快照。
    final refreshed = _mergePayload(
      current,
      snapshot,
      forceUnavailable: outcome.issue != null,
      failureIssue: outcome.issue,
    );
    await _deps.sessionRepo.updateMessageContent(
      summaryMessageId,
      jsonEncode(refreshed.toJson()),
    );
    return ObservationRetryResult(
      refreshed: true,
      payload: refreshed,
      issue: outcome.issue,
    );
  }

  /// 回读本轮快照（R-019 拆出：_retryRound 的读快照段）。
  Future<SummaryObservationSnapshot> _readSnapshot(
    String sessionId,
    String diagnosisMessageId,
    String materialText,
  ) async {
    final outlineText = await _outlineTextFor(sessionId);
    final otherChaptersText = await otherChaptersTextFor(
      sessionRepo: _deps.sessionRepo,
      chapterRepo: _deps.chapterRepo,
      referenceRepo: _deps.referenceRepo,
      sessionId: sessionId,
    );
    return SummaryObservationReader(
      observationRepo: _deps.observationRepo,
      diagnosisRepo: _deps.diagnosisRepo,
    ).readRound(
      sessionId: sessionId,
      diagnosisMessageId: diagnosisMessageId,
      chapterText: materialText,
      outlineText: outlineText,
      otherChaptersText: otherChaptersText,
    );
  }

  /// 设定大纲材料（R-019 拆出：_retryRound 的 outlineText 解析）。
  ///
  /// 传章正文 / 设定大纲材料：不传 ⇒ 引文核验「未测」，重试路径与首轮口径不一致
  /// （首轮 handler 是传的），「再观察一次」就会拿到未核验的剧情层。
  /// 未注入 `outlineRepo` ⇒ null（该来源「未测」，不推默认）。
  Future<String?> _outlineTextFor(String sessionId) async {
    final outlineRepo = _deps.outlineRepo;
    if (outlineRepo == null) return null;
    return DiagnosisOutlineMaterialReader(
      referenceRepo: _deps.referenceRepo,
      chapterRepo: _deps.chapterRepo,
      outlineRepo: outlineRepo,
    ).read(sessionId);
  }

  /// 解析本轮可观察原文：会话章节绑定 ⇒ 章节正文；否则按主引用（chapter）取正文。
  /// 取到文本后的 trim / 空判 / hash 一律走 [diagnosisSourceFromText]，与主链路同源；
  /// 解析不到 ⇒ null（卡片侧明示「无法取得原文，未重跑」，不静默）。
  Future<DiagnosisSource?> resolveObservationSource(String sessionId) async {
    final session = await _deps.sessionRepo.getSession(sessionId);
    final boundChapterId = session?.chapterId?.trim();
    if (boundChapterId != null && boundChapterId.isNotEmpty) {
      final chapter = await _deps.chapterRepo.getChapter(boundChapterId);
      return diagnosisSourceFromText(
        chapter?.content,
        origin: DiagnosisSourceOrigin.binding,
        stage: 'observation',
      );
    }

    final refs = await _deps.referenceRepo.listReferences(sessionId);
    final primary = refs.isEmpty
        ? null
        : refs.firstWhere((r) => r.isPrimary == 1, orElse: () => refs.first);
    if (primary == null || primary.refType != 'chapter') return null;
    final chapter = await _deps.chapterRepo.getChapter(primary.refId);
    return diagnosisSourceFromText(
      chapter?.content,
      origin: DiagnosisSourceOrigin.reference,
      stage: 'observation',
    );
  }

  /// 把 reader 快照合并进既有 payload：保留结论 / 症候 / 建议等字段，
  /// 只刷新剧情层条目、状态与失败分型。
  ///
  /// [forceUnavailable] 为本轮观察失败（`outcome.issue != null`）：旧观察行属于
  /// 上一轮，状态固定 unavailable、条目与四类计数清空，失败分型取 [failureIssue]；
  /// 成功则沿用本轮快照的状态、条目与计数（G8 / unbacked / rejected / shortSkipped
  /// 不被重试抹成 0）。
  DiagnosisSummaryCardPayload _mergePayload(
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
      advice: current.advice,
      chapterTitle: current.chapterTitle,
      discovery: current.discovery,
      rootCauseAnalysis: current.rootCauseAnalysis,
      feedbackSummary: current.feedbackSummary,
      nextFocus: current.nextFocus,
      // T-20261219-21：逐字段重建时**必须**同抄 currentGoals，否则「再观察一次」
      // 会把本章练习项整块抹掉（与下方 diagnosisOutcome 同一条纪律）。
      currentGoals: current.currentGoals,
      rejectedObservationCount: forceUnavailable ? 0 : snapshot.rejectedCount,
      unbackedObservationCount: forceUnavailable ? 0 : snapshot.unbackedCount,
      outlineSourcedCount: forceUnavailable ? 0 : snapshot.outlineSourcedCount,
      crossChapterSourcedCount: forceUnavailable
          ? 0
          : snapshot.crossChapterSourcedCount,
      shortSkippedCount: forceUnavailable ? 0 : snapshot.shortSkippedCount,
      // ADR-0023：台账键必须保留——逐字段重建时漏抄，「再观察一次」就会把
      // diagnosisOutcome 整条抹掉（失败轮台账静默丢失）。
      diagnosisOutcome: current.diagnosisOutcome,
    );
  }
}
