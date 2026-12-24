// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal：
// ignore_for_file: prefer_initializing_formals

// ─────────────────────────────────────────────────────────────
// DiagnosisEntryObservationBackfill — 诊断入口观察异步尾任务编排（T-20261223-01）
//
// 职责边界：
//   · 观察不在主诊断等待链上：主链落库后即收尾，本协作者作为异步尾任务跑
//     入口观察；完成后回读本轮快照、覆盖写回摘要卡消息行（剧情层回填）。
//   · 失败 / 超时落明确失败态：卡行不落 present；error_logs / 调试日志带
//     stage=entry_observation_async 与 reason；回填自身异常不上抛、不影响主链。
//   · 不新增 LLM 口径：复用 DiagnosisEntryObservationService；不写聊天消息、
//     零新增 prompt 文本；同 messageId 查表短路保留，不二次计费。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_service.dart';
import 'package:writingcoach/services/diagnosis_outline_material.dart';
import 'package:writingcoach/services/diagnosis_read_prefetch.dart';
import 'package:writingcoach/services/diagnosis_summary_payload_builder.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';

/// 入口观察尾任务超时守卫：观察调用中位 37.91 s、实测上限 48.64 s；
/// 留足余量后仍超时即判失败态，不等后台挂起的流。
const Duration kEntryObservationBackfillTimeout = Duration(minutes: 2);

/// 诊断入口观察异步回填协作者（仓储可空：未装配 ⇒ 尾任务空转，不抛、不阻断主链）。
class DiagnosisEntryObservationBackfill {
  final SessionRepository _sessionRepo;
  final DiagnosisRepository _diagnosisRepo;
  final EditorObservationRepository? _observationRepo;
  final ReferenceCapability _referenceRepo;
  final ChapterRepository _chapterRepo;
  final OutlineRepository? _outlineRepo;
  final LlmClient _llmClient;

  /// T-20261224-01：回填行落库成功后的通知回调（messageId, sessionId）。
  /// 服务层不 import providers：由上层装配注入，事件经回调交到 provider 层置脏。
  /// 可选；未装配则不通知（不破坏既有测试构造）。
  final void Function(String messageId, String sessionId)? _onApplied;

  const DiagnosisEntryObservationBackfill({
    required SessionRepository sessionRepo,
    required DiagnosisRepository diagnosisRepo,
    required EditorObservationRepository? observationRepo,
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    required OutlineRepository? outlineRepo,
    required LlmClient llmClient,
    void Function(String messageId, String sessionId)? onApplied,
  }) : _sessionRepo = sessionRepo,
       _diagnosisRepo = diagnosisRepo,
       _observationRepo = observationRepo,
       _referenceRepo = referenceRepo,
       _chapterRepo = chapterRepo,
       _outlineRepo = outlineRepo,
       _llmClient = llmClient,
       _onApplied = onApplied;

  /// 跑一轮入口观察并回填摘要卡剧情层；全程 catch，不上抛。
  Future<void> run({
    required String sessionId,
    required String diagnosisMessageId,
    String? materialText,
    String? targetRefType,
    String? targetRefId,
  }) async {
    DiagnosisEntryObservationOutcome? outcome;
    try {
      outcome =
          await DiagnosisEntryObservationService(
                llmClient: _llmClient,
                observationRepo: _observationRepo,
              )
              .runOnce(
                sessionId: sessionId,
                messageId: diagnosisMessageId,
                materialText: materialText,
                targetRefType: targetRefType,
                targetRefId: targetRefId,
              )
              .timeout(kEntryObservationBackfillTimeout);
    } on TimeoutException {
      _captureFailure(sessionId, diagnosisMessageId, 'timeout', null, null);
      return;
    } catch (e, s) {
      _captureFailure(sessionId, diagnosisMessageId, 'error', e, s);
      return;
    }

    try {
      final snapshot = await _readSnapshot(
        sessionId: sessionId,
        diagnosisMessageId: diagnosisMessageId,
        materialText: materialText,
      );
      final appliedMessageId = await _writeBackfill(
        sessionId,
        snapshot,
        outcome.issue,
      );
      // T-20261224-01：落库成功（present 或 unavailable 均已落库）后通知读取侧重取；
      // 未写行（summaries 为空）不发事件。
      if (appliedMessageId != null) {
        _onApplied?.call(appliedMessageId, sessionId);
      }
    } catch (e, s) {
      _captureFailure(sessionId, diagnosisMessageId, 'backfill', e, s);
    }
  }

  /// 回读本轮快照（口径与首轮插卡一致：章正文 / 大纲材料 / 别章正文）。
  Future<SummaryObservationSnapshot> _readSnapshot({
    required String sessionId,
    required String diagnosisMessageId,
    String? materialText,
  }) async {
    final outlineText = await DiagnosisOutlineMaterialReader(
      referenceRepo: _referenceRepo,
      chapterRepo: _chapterRepo,
      outlineRepo: _outlineRepo,
    ).read(sessionId);
    final otherChaptersText = await otherChaptersTextFor(
      sessionRepo: _sessionRepo,
      chapterRepo: _chapterRepo,
      referenceRepo: _referenceRepo,
      sessionId: sessionId,
    );
    return SummaryObservationReader(
      observationRepo: _observationRepo,
      diagnosisRepo: _diagnosisRepo,
    ).readRound(
      sessionId: sessionId,
      diagnosisMessageId: diagnosisMessageId,
      chapterText: materialText,
      outlineText: outlineText,
      otherChaptersText: otherChaptersText,
    );
  }

  /// 覆盖写回最新摘要卡行：成功沿用快照；失败分型（issue != null）落
  /// unavailable + 对应 issue，不冒充 present。返回被写回的消息 id；无摘要行
  /// 可写时返回 null（不发落定事件）。
  Future<String?> _writeBackfill(
    String sessionId,
    SummaryObservationSnapshot snapshot,
    String? issue,
  ) async {
    final messages = await _sessionRepo.listMessages(sessionId);
    final summaries = messages
        .where((m) => m.messageType == 'diagnosis_summary')
        .toList();
    if (summaries.isEmpty) return null;
    final current = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaries.last.content) as Map<String, dynamic>,
    );
    final forceUnavailable = issue != null;
    final merged = const DiagnosisSummaryPayloadBuilder().mergePlotLayer(
      current,
      snapshot,
      forceUnavailable: forceUnavailable,
      failureIssue: issue,
    );
    await _sessionRepo.updateMessageContent(
      summaries.last.id,
      jsonEncode(merged.toJson()),
    );
    return summaries.last.id;
  }

  /// 失败留痕（stage=entry_observation_async；R-028 禁止空 catch）。
  void _captureFailure(
    String sessionId,
    String messageId,
    String reason,
    Object? e,
    StackTrace? s,
  ) {
    debugPrint(
      '[EntryObservationBackfill] $reason sessionId=$sessionId '
      'messageId=$messageId error=$e',
    );
    ErrorHandler.instance.captureError(
      level: 'warn',
      category: 'api',
      message: '诊断入口观察异步回填失败（不阻断诊断）',
      context: {
        'stage': 'entry_observation_async',
        'reason': reason,
        'sessionId': sessionId,
        'messageId': messageId,
        'error': '$e',
      },
      stack: s?.toString(),
    );
  }
}
