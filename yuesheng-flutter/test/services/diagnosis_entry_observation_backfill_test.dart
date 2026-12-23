// ─────────────────────────────────────────────────────────────
// diagnosis_entry_observation_backfill_test — T-20261223-01 定向覆盖
//
// 1. 成功回填：观察落库后摘要卡行翻 present，既有结论 / 练习项保留。
// 2. 失败态：观察调用抛错 ⇒ 卡行 unavailable+error，不落 present、不上抛。
// 3. 不重复计费：同 messageId 二次 run 不二次进模型调用。
// 4. 主链不被尾任务阻塞：backfill.run 为独立 Future，编排层不 await 观察
//    （时序由 handler 装配点保证；本文件只验回填与失败态本身）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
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

// ── 夹具 ──────────────────────────────────────────────────────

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
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话动态",
      "phenomenon": "填充现象-对话节奏，中段偏快一处",
      "evidence": ["雨夜，主角独自走在长街上"],
      "reader_impact": "信息适中",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "character_depth",
      "dimension_name": "角色立体度",
      "phenomenon": "填充现象-人物层次，两处偏弱",
      "evidence": ["雨夜，主角独自走在长街上"],
      "reader_impact": "形象尚可",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["$dimension"]
}''';

/// 计数 Fake LLM：覆盖非流式入口，记录调用次数与入参。
class _CountingLlm extends LlmClient {
  _CountingLlm({this.response, this.error});

  final Exception? error;
  String? response;
  int metaCalls = 0;
  List<ChatMessage> captured = [];

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    metaCalls++;
    captured = messages;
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

  DiagnosisSummaryCardPayload _seedPayload({
    String conclusion = '首轮结论',
    List<String>? goals,
  }) => DiagnosisSummaryCardPayload(
    conclusion: conclusion,
    diagnosisId: '',
    keepCount: 0,
    watchCount: 0,
    styleCount: 0,
    currentGoals: goals,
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

  Future<void> _seedSummaryRow(DiagnosisSummaryCardPayload payload) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'summary-1',
            sessionId: sessionId,
            role: 'assistant',
            content: jsonEncode(payload.toJson()),
            messageType: const Value('diagnosis_summary'),
          ),
        );
  }

  Future<DiagnosisSummaryCardPayload?> _readSummaryPayload() async {
    final msgs = await sessionRepo.listMessages(sessionId);
    final summaries = msgs
        .where((m) => m.messageType == 'diagnosis_summary')
        .toList();
    if (summaries.isEmpty) return null;
    return DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaries.last.content) as Map<String, dynamic>,
    );
  }

  DiagnosisEntryObservationBackfill _buildBackfill(_CountingLlm llm) =>
      DiagnosisEntryObservationBackfill(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        outlineRepo: null,
        llmClient: llm,
      );

  test('成功回填：观察落库后摘要卡行翻 present，既有结论 / 练习项保留', () async {
    await _insertDiagnosisMessage('msg-1');
    await _seedSummaryRow(_seedPayload(goals: const ['本章练习项']));
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '回填现象，出现两处')}\n[/YS_EDITOR]',
    );

    await _buildBackfill(llm).run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-1',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(await observationRepo.countObservations(sessionId), 1);
    final payload = await _readSummaryPayload();
    expect(payload, isNotNull);
    expect(payload!.observationStatus, kObservationStatusPresent);
    expect(payload.observations, isNotEmpty);
    expect(
      payload.observations.any((o) => o.phenomenon == '回填现象，出现两处'),
      isTrue,
    );
    // 非剧情层字段逐字段保留（回填只换剧情层）。
    expect(payload.conclusion, '首轮结论');
    expect(payload.currentGoals, const ['本章练习项']);
  });

  test('失败态：观察调用抛错 ⇒ 卡行 unavailable+error，不落 present、不上抛', () async {
    await _insertDiagnosisMessage('msg-2');
    await _seedSummaryRow(_seedPayload());
    final llm = _CountingLlm(error: Exception('观察链路网络错误'));

    // 尾任务不得把异常上抛给主链。
    await _buildBackfill(llm).run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-2',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(await observationRepo.countObservations(sessionId), 0);
    final payload = await _readSummaryPayload();
    expect(payload, isNotNull);
    expect(payload!.observationStatus, kObservationStatusUnavailable);
    expect(payload.observationIssue, kObservationIssueError);
    expect(payload.observations, isEmpty);
  });

  test('不重复计费：同 messageId 二次 run 不二次进模型调用', () async {
    await _insertDiagnosisMessage('msg-3');
    await _seedSummaryRow(_seedPayload());
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '计费现象，两处')}\n[/YS_EDITOR]',
    );
    final backfill = _buildBackfill(llm);

    await backfill.run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-3',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );
    await backfill.run(
      sessionId: sessionId,
      diagnosisMessageId: 'msg-3',
      materialText: '待观察正文：雨夜，主角独自走在长街上。',
    );

    expect(llm.metaCalls, 1, reason: '查表短路，第二次不进模型调用');
    expect(await observationRepo.countObservations(sessionId), 1);
  });
}
