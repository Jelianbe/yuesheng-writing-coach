// ─────────────────────────────────────────────────────────────
// observation_backfill_callback_test — T-20261224-01 回填落定回调接缝
//
// 覆盖：
//  1. 成功回填：onApplied 以（摘要 messageId, sessionId）回调一次。
//  2. 失败回填（llm 抛错 ⇒ unavailable 落库）：onApplied 仍回调（AC3：
//     失败态 UI 也要能从空占位/重试态刷新到 unavailable 文案）。
//  3. 无摘要行：不写库、不发回调。
//
// 本文件只验回调接缝；信号置脏 / 宿主水合见 providers 与 widgets 侧用例。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_backfill.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';

String _editorJson(String dimension, String phenomenon) =>
    '''
{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "$dimension",
      "dimension_name": "人物能动性",
      "phenomenon": "$phenomenon",
      "evidence": ["雨夜，主角独自走在长街上"],
      "reader_impact": "读者难以代入",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["$dimension"]
}''';

class _CountingLlm extends LlmClient {
  _CountingLlm({this.response, this.error});
  final Exception? error;
  String? response;

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    if (error != null) throw error!;
    return ChatCompletionResult(content: response ?? '', finishReason: 'stop');
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late DiagnosisRepository diagnosisRepo;
  late EditorObservationRepository observationRepo;
  late ReferenceRepository referenceRepo;
  late ChapterRepository chapterRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    observationRepo = EditorObservationRepository(db);
    referenceRepo = ReferenceRepository(db);
    chapterRepo = ChapterRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() async => db.close());

  DiagnosisSummaryCardPayload _seedPayload() => DiagnosisSummaryCardPayload(
    conclusion: '首轮结论',
    diagnosisId: '',
    keepCount: 0,
    watchCount: 0,
    styleCount: 0,
  );

  Future<void> _insertDiagnosisMessage(String messageId) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: messageId,
            sessionId: sessionId,
            role: 'assistant',
            content: 'fixture',
          ),
        );
  }

  Future<void> _seedSummaryRow(String rowId) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: rowId,
            sessionId: sessionId,
            role: 'assistant',
            content: jsonEncode(_seedPayload().toJson()),
            messageType: const Value('diagnosis_summary'),
          ),
        );
  }

  DiagnosisEntryObservationBackfill _build(
    _CountingLlm llm,
    List<({String messageId, String sessionId})> events,
  ) => DiagnosisEntryObservationBackfill(
    sessionRepo: sessionRepo,
    diagnosisRepo: diagnosisRepo,
    observationRepo: observationRepo,
    referenceRepo: referenceRepo,
    chapterRepo: chapterRepo,
    outlineRepo: null,
    llmClient: llm,
    onApplied: (messageId, sid) =>
        events.add((messageId: messageId, sessionId: sid)),
  );

  test('成功回填：onApplied 以摘要行 id + sessionId 回调一次', () async {
    await _insertDiagnosisMessage('msg-1');
    await _seedSummaryRow('summary-1');
    final events = <({String messageId, String sessionId})>[];
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '回填现象，出现两处')}\n[/YS_EDITOR]',
    );

    await _build(llm, events).run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-1',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(events.length, 1);
    expect(events.single.messageId, 'summary-1');
    expect(events.single.sessionId, sessionId);
  });

  test('失败回填（unavailable）：onApplied 仍回调一次（AC3 失败态也要刷新）', () async {
    await _insertDiagnosisMessage('msg-2');
    await _seedSummaryRow('summary-2');
    final events = <({String messageId, String sessionId})>[];
    final llm = _CountingLlm(error: Exception('观察链路网络错误'));

    await _build(llm, events).run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-2',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(events.length, 1);
    expect(events.single.messageId, 'summary-2');
    final summaries = await sessionRepo
        .listMessages(sessionId)
        .then((ms) => ms.where((m) => m.messageType == 'diagnosis_summary'));
    final payload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaries.last.content) as Map<String, dynamic>,
    );
    expect(payload.observationStatus, kObservationStatusUnavailable);
  });

  test('无摘要行：不写库、不发回调', () async {
    await _insertDiagnosisMessage('msg-3');
    final events = <({String messageId, String sessionId})>[];
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '现象')}\n[/YS_EDITOR]',
    );

    await _build(llm, events).run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-3',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(events, isEmpty);
  });
}
