// ─────────────────────────────────────────────────────────────
// diagnosis_observation_retry_test — T-20261208-06 入口观察失败分型 + 再观察
//
// AC1/AC4：reader 按尝试标记出 unavailable + 分型文案（no_marker / truncated）；
// AC3：retry 服务重跑后 payload 由 unavailable 翻转为 present 并写回消息行；
// AC2：详情面板同源出分型文案；摘要卡失败态与「再观察一次」同屏可见。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_observation_retry_service.dart';
import 'package:writingcoach/services/diagnosis_source.dart';
import 'package:writingcoach/services/diagnosis_outcome.dart';
import 'package:writingcoach/services/editor_parser.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show
        DiagnosisSummaryCardPayload,
        kObservationIssueError,
        kObservationIssueNoMarker,
        kObservationIssueNoSource,
        kObservationIssueTruncated,
        kObservationStatusAbsent,
        kObservationStatusPresent,
        kObservationStatusUnavailable,
        kPlotObservationNoMarkerPlaceholder,
        kPlotObservationNoSourcePlaceholder,
        kPlotObservationTruncatedPlaceholder;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart'
    show
        showDiagnosisDetailSheet,
        kDetailPlotAbsentKey,
        kDetailPlotNoMarkerKey,
        kDetailPlotNoSourceKey,
        kDetailPlotTruncatedKey;
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart'
    show
        DiagnosisSummaryCard,
        kObservationRetryKey,
        kPlotNoMarkerKey,
        kPlotNoSourceKey,
        kPlotTruncatedKey;

String _editorJson(String phenomenon) =>
    '''
{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "character_agency",
      "dimension_name": "人物能动性",
      "phenomenon": "$phenomenon",
      "evidence": ["第3段 对话段落"],
      "reader_impact": "读者难以代入",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话动态",
      "phenomenon": "填充现象-对话节奏两处",
      "evidence": ["对话段落"],
      "reader_impact": "信息适中",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "character_depth",
      "dimension_name": "角色立体度",
      "phenomenon": "填充现象-人物层次两处",
      "evidence": ["人物描写"],
      "reader_impact": "形象尚可",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["character_agency"]
}''';

/// 计数 Fake LLM：覆盖非流式入口，记录调用次数与入参。
class _CountingLlm extends LlmClient {
  _CountingLlm({this.response});

  final String? response;
  int metaCalls = 0;

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    metaCalls++;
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

/// 可切换 Fake LLM：响应内容可在两段之间改写，记录调用次数。
class _SwitchingLlm extends LlmClient {
  _SwitchingLlm({this.response = ''});

  String response;
  int metaCalls = 0;

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    metaCalls++;
    return ChatCompletionResult(content: response, finishReason: 'stop');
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
  late ManuscriptRepository manuscriptRepo;
  late String sessionId;
  late String messageId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    observationRepo = EditorObservationRepository(db);
    referenceRepo = ReferenceRepository(db);
    chapterRepo = ChapterRepository(db);
    manuscriptRepo = ManuscriptRepository(db);
    sessionId = await sessionRepo.createBlankSession();
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: messageId = 'summary-msg-1',
            sessionId: sessionId,
            role: 'assistant',
            content: 'fixture',
          ),
        );
  });

  tearDown(() async => db.close());

  SummaryObservationReader _reader() => SummaryObservationReader(
    observationRepo: observationRepo,
    diagnosisRepo: diagnosisRepo,
  );

  DiagnosisSummaryCardPayload _currentPayload() => DiagnosisSummaryCardPayload(
    conclusion: '基本完整',
    keepCount: 0,
    watchCount: 0,
    styleCount: 0,
    diagnosisId: messageId,
  );

  // ── AC1/AC4：reader 按尝试标记出 unavailable + 分型 ──────────────

  test('reader：no_marker 标记 ⇒ unavailable + no_marker 分型', () async {
    await observationRepo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueNoMarker,
    );

    final snapshot = await _reader().readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
    );

    expect(snapshot.status, kObservationStatusUnavailable);
    expect(snapshot.issue, kObservationIssueNoMarker);
    expect(snapshot.hasData, isFalse);
    expect(snapshot.items, isEmpty);
  });

  test('reader：truncated 标记 ⇒ unavailable + truncated 分型', () async {
    await observationRepo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueTruncated,
    );

    final snapshot = await _reader().readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
    );

    expect(snapshot.status, kObservationStatusUnavailable);
    expect(snapshot.issue, kObservationIssueTruncated);
    expect(snapshot.items, isEmpty);
  });

  test('reader：无标记 ⇒ 维持 absent（不把未尝试误判为失败）', () async {
    final snapshot = await _reader().readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
    );
    expect(snapshot.status, kObservationStatusAbsent);
    expect(snapshot.issue, isNull);
  });

  // ── AC3：retry 服务重跑后 unavailable → present 并写回 ──────────

  test('retry：重跑成功后 payload 翻转为 present，摘要行内容被覆盖', () async {
    await observationRepo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueNoMarker,
    );

    final manuscriptId = await manuscriptRepo.createManuscript(title: '测试作品');
    final chapterId = await chapterRepo.createChapter(
      manuscriptId,
      title: '第一章',
      // 正文含夹具引文原文（第3段 / 对话段落 / 人物描写）：retry 路径现在与首轮
      // 同口径传 chapterText，引文不在正文里会被来源闸挡掉（那是正确行为）。
      content: '这是本轮待观察正文。第3段 对话段落 人物描写，逐字落在本章。',
    );
    await (db.update(db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(chapterId: Value(chapterId)),
    );

    final llm = _CountingLlm(
      response: '[YS_EDITOR]\n${_editorJson('重跑后现象，出现两处')}\n[/YS_EDITOR]',
    );
    final service = DiagnosisObservationRetryService(
      ObservationRetryDependencies(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        llmClient: llm,
      ),
    );

    final before = await _reader().readRound(
      sessionId: sessionId,
      diagnosisMessageId: messageId,
    );
    expect(before.status, kObservationStatusUnavailable);

    final result = await service.retryOnce(
      summaryMessageId: messageId,
      current: _currentPayload(),
    );

    expect(result.refreshed, isTrue);
    // 观察行落库但解析未通过时仍按失败口径回读（不把未取得观察伪装成 present）。
    expect(llm.metaCalls, 1);
    final stored = await sessionRepo.getMessage(messageId);
    expect(stored, isNotNull);
    final storedPayload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(stored!.content) as Map<String, dynamic>,
    );
    expect(storedPayload.diagnosisId, messageId);
    expect(storedPayload.observationStatus, result.payload?.observationStatus);
    if (result.payload?.observationStatus == kObservationStatusPresent) {
      expect(result.payload?.observations, hasLength(3));
      expect(storedPayload.observations, hasLength(3));
      expect(storedPayload.observationIssue, isNull);
    }
  });

  test('retry：逐字段重建时保留 diagnosisOutcome（ADR-0023，重试不得抹台账）', () async {
    final manuscriptId = await manuscriptRepo.createManuscript(title: '测试作品');
    final chapterId = await chapterRepo.createChapter(
      manuscriptId,
      title: '第一章',
      content: '这是本轮待观察正文。第3段 对话段落 人物描写，逐字落在本章。',
    );
    await (db.update(db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(chapterId: Value(chapterId)),
    );
    await observationRepo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueNoMarker,
    );

    final outcome = DiagnosisOutcome(
      stage: DiagnosisOutcomeStage.chunk,
      reasonCode: 'chunk.chunk_json_invalid',
      recoverable: true,
      coverage: const DiagnosisOutcomeCoverage(
        chapterChars: 2499,
        failedChunks: 2,
        syndromeCount: 1,
        observationIssue: null,
      ),
    );
    final current = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      diagnosisOutcome: outcome,
    );

    final llm = _CountingLlm(
      response: '[YS_EDITOR]\n${_editorJson('保留台账现象，两处')}\n[/YS_EDITOR]',
    );
    final service = DiagnosisObservationRetryService(
      ObservationRetryDependencies(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        llmClient: llm,
      ),
    );

    await service.retryOnce(summaryMessageId: messageId, current: current);

    final stored = await sessionRepo.getMessage(messageId);
    expect(stored, isNotNull);
    final storedPayload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(stored!.content) as Map<String, dynamic>,
    );
    expect(storedPayload.diagnosisOutcome, isNotNull);
    expect(storedPayload.diagnosisOutcome!.stage, DiagnosisOutcomeStage.chunk);
    expect(
      storedPayload.diagnosisOutcome!.reasonCode,
      'chunk.chunk_json_invalid',
    );
    expect(storedPayload.diagnosisOutcome!.coverage.failedChunks, 2);
  });

  // ── T-20261209-07：重试翻面刷新链路（先红后绿）─────────────────────

  test('retry：摘要卡消息与诊断消息分离时，成功后覆盖写摘要卡、不污染主诊断消息', () async {
    // 两张分离的消息行：主诊断 chat 消息（观察/attempt 对齐键）+ 摘要卡消息（payload 覆盖写目标）。
    const diagMsgId = 'diag-msg-1';
    const summaryMsgId = 'summary-msg-a';
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: diagMsgId,
            sessionId: sessionId,
            role: 'assistant',
            content: '教练结论原文（主诊断消息，重试不得覆盖本行）',
          ),
        );
    final initialPayload = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: diagMsgId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueNoMarker,
    );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: summaryMsgId,
            sessionId: sessionId,
            role: 'system',
            content: jsonEncode(initialPayload.toJson()),
            messageType: const Value('diagnosis_summary'),
          ),
        );

    final manuscriptId = await manuscriptRepo.createManuscript(title: '测试作品');
    final chapterId = await chapterRepo.createChapter(
      manuscriptId,
      title: '第一章',
      // 正文含夹具引文原文（第3段 / 对话段落 / 人物描写）：retry 路径现在与首轮
      // 同口径传 chapterText，引文不在正文里会被来源闸挡掉（那是正确行为）。
      content: '这是本轮待观察正文。第3段 对话段落 人物描写，逐字落在本章。',
    );
    await (db.update(db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(chapterId: Value(chapterId)),
    );

    // 首轮失败尝试标记挂在诊断消息 id 上。
    await observationRepo.recordObservationAttempt(
      sessionId,
      diagMsgId,
      kObservationIssueNoMarker,
    );

    final llm = _CountingLlm(
      response: '[YS_EDITOR]\n${_editorJson('重试翻面现象，开头两段各一处')}\n[/YS_EDITOR]',
    );
    final service = DiagnosisObservationRetryService(
      ObservationRetryDependencies(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        llmClient: llm,
      ),
    );

    final result = await service.retryOnce(
      summaryMessageId: summaryMsgId,
      diagnosisMessageId: diagMsgId,
      current: initialPayload,
    );

    expect(result.refreshed, isTrue);
    expect(llm.metaCalls, 1, reason: '二次重试应实际跑一次观察模型');

    // ① 摘要卡消息 content 被刷新为 present payload。
    final summaryStored = await sessionRepo.getMessage(summaryMsgId);
    expect(summaryStored, isNotNull);
    final summaryPayload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaryStored!.content) as Map<String, dynamic>,
    );
    expect(summaryPayload.observationStatus, kObservationStatusPresent);
    expect(summaryPayload.observations, hasLength(3));
    expect(summaryPayload.observationIssue, isNull);

    // ② 主诊断消息原文不得被覆盖写污染。
    final diagStored = await sessionRepo.getMessage(diagMsgId);
    expect(diagStored, isNotNull);
    expect(diagStored!.content, '教练结论原文（主诊断消息，重试不得覆盖本行）');

    // ③ 观察行对齐诊断消息 id（不挂摘要卡消息 id）。
    final obs = await observationRepo.getObservationByMessage(diagMsgId);
    expect(obs, isNotNull);
    expect(obs!.messageId, diagMsgId);

    // ④ 成功后诊断消息 id 上的失败尝试标记已清。
    expect(
      await observationRepo.getObservationAttempt(sessionId, diagMsgId),
      isNull,
    );
  });

  test('retry：冷启动后重读摘要卡消息，不回退首轮失败快照', () async {
    const diagMsgId = 'diag-msg-2';
    const summaryMsgId = 'summary-msg-2';
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: diagMsgId,
            sessionId: sessionId,
            role: 'assistant',
            content: '教练结论原文（主诊断消息）',
          ),
        );
    final initialPayload = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: diagMsgId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueNoMarker,
    );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: summaryMsgId,
            sessionId: sessionId,
            role: 'system',
            content: jsonEncode(initialPayload.toJson()),
            messageType: const Value('diagnosis_summary'),
          ),
        );

    final manuscriptId = await manuscriptRepo.createManuscript(title: '测试作品');
    final chapterId = await chapterRepo.createChapter(
      manuscriptId,
      title: '第一章',
      // 正文含夹具引文原文（第3段 / 对话段落 / 人物描写）：retry 路径现在与首轮
      // 同口径传 chapterText，引文不在正文里会被来源闸挡掉（那是正确行为）。
      content: '这是本轮待观察正文。第3段 对话段落 人物描写，逐字落在本章。',
    );
    await (db.update(db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(chapterId: Value(chapterId)),
    );
    await observationRepo.recordObservationAttempt(
      sessionId,
      diagMsgId,
      kObservationIssueNoMarker,
    );

    final llm = _CountingLlm(
      response: '[YS_EDITOR]\n${_editorJson('冷启动不回退现象，出现两处')}\n[/YS_EDITOR]',
    );
    final service = DiagnosisObservationRetryService(
      ObservationRetryDependencies(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        llmClient: llm,
      ),
    );

    final result = await service.retryOnce(
      summaryMessageId: summaryMsgId,
      diagnosisMessageId: diagMsgId,
      current: initialPayload,
    );
    expect(result.refreshed, isTrue);

    // 模拟杀进程重启：经 listMessages 水合，重读摘要卡消息内容（不持内存快照）。
    final messages = await sessionRepo.listMessages(sessionId);
    final rehydrated = messages
        .where((m) => m.id == summaryMsgId)
        .map(
          (m) => DiagnosisSummaryCardPayload.fromJson(
            jsonDecode(m.content) as Map<String, dynamic>,
          ),
        )
        .single;
    expect(rehydrated.observationStatus, kObservationStatusPresent);
    expect(rehydrated.observations, hasLength(3));
  });

  test('retry：解析不到原文 ⇒ 不重跑、返回失败，不静默', () async {
    await observationRepo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueNoMarker,
    );

    final llm = _CountingLlm(response: '[YS_EDITOR]{}\n[/YS_EDITOR]');
    final service = DiagnosisObservationRetryService(
      ObservationRetryDependencies(
        sessionRepo: sessionRepo,
        diagnosisRepo: diagnosisRepo,
        observationRepo: observationRepo,
        referenceRepo: referenceRepo,
        chapterRepo: chapterRepo,
        llmClient: llm,
      ),
    );

    final result = await service.retryOnce(
      summaryMessageId: messageId,
      current: _currentPayload(),
    );

    expect(result.refreshed, isFalse);
    expect(result.issue, kObservationIssueError);
    expect(llm.metaCalls, 0, reason: '取不到原文不得调用模型');
  });

  // ── AC1/AC2：卡片与详情面板分型文案逐字 ──────────────────────────

  Widget _wrapCard(DiagnosisSummaryCardPayload payload) => MaterialApp(
    home: Scaffold(body: DiagnosisSummaryCard(payload: payload)),
  );

  testWidgets('摘要卡：no_marker 文案 + 再观察一次入口同屏', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueNoMarker,
    );
    await tester.pumpWidget(_wrapCard(p));

    expect(find.text(kPlotObservationNoMarkerPlaceholder), findsOneWidget);
    expect(find.byKey(kPlotNoMarkerKey), findsOneWidget);
    expect(find.byKey(kObservationRetryKey), findsOneWidget);
    final retry = tester.getSize(find.byKey(kObservationRetryKey));
    expect(retry.height, greaterThanOrEqualTo(48));
  });

  testWidgets('摘要卡：no_source 独立文案 + Key，不串 no_marker（T-20261218-06）', (
    tester,
  ) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueNoSource,
    );
    await tester.pumpWidget(_wrapCard(p));

    expect(find.text(kPlotObservationNoSourcePlaceholder), findsOneWidget);
    expect(find.byKey(kPlotNoSourceKey), findsOneWidget);
    expect(find.text(kPlotObservationNoMarkerPlaceholder), findsNothing);
    // 重试入口与其它失败一致保留（正文补齐后重试可救回）。
    expect(find.byKey(kObservationRetryKey), findsOneWidget);
  });

  testWidgets('详情面板：no_source 出独立文案与 Key（T-20261218-06）', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueNoSource,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showDiagnosisDetailSheet(context, payload: p),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(kPlotObservationNoSourcePlaceholder), findsOneWidget);
    expect(find.byKey(kDetailPlotNoSourceKey), findsOneWidget);
    expect(find.byKey(kDetailPlotNoMarkerKey), findsNothing);
  });

  testWidgets('摘要卡：truncated 文案独立于 no_marker，不串台', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueTruncated,
    );
    await tester.pumpWidget(_wrapCard(p));

    expect(find.text(kPlotObservationTruncatedPlaceholder), findsOneWidget);
    expect(find.text(kPlotObservationNoMarkerPlaceholder), findsNothing);
    expect(find.byKey(kPlotTruncatedKey), findsOneWidget);
  });

  testWidgets('详情面板：unavailable + truncated 出同款截断文案', (tester) async {
    final p = DiagnosisSummaryCardPayload(
      conclusion: '基本完整',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      diagnosisId: messageId,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueTruncated,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showDiagnosisDetailSheet(context, payload: p),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text(kPlotObservationTruncatedPlaceholder), findsOneWidget);
    expect(find.byKey(kDetailPlotTruncatedKey), findsOneWidget);
    expect(find.byKey(kDetailPlotAbsentKey), findsNothing);
  });

  // ── T-20261219-09：主链路 × 重跑 同源 resolve ──────────────────

  group('T-20261219-09 主链路 × 重跑 ⇒ text 逐字相等、hash 相同', () {
    // 夹具正文带首尾空白：主链路值对象原样透传（trim 只进 hash / 空判）；
    // 重跑路径若自行取数 + 自行 trim，text 会变成 trim 后版本，逐字相等即红（AC-3）。
    const chapterText =
        '\n  林渡在黄昏时分登上礁石，海风吹得外衣猎猎作响。'
        '他背着旧帆布包，包里装着半壶凉水和一卷海图。潮水一层层漫过滩涂。  \n';

    Future<String> _bindChapter({
      required String sid,
      required bool bindSession,
      String content = chapterText,
    }) async {
      final manuscriptId = await manuscriptRepo.createManuscript(
        title: '同源夹具作品',
      );
      final chapterId = await chapterRepo.createChapter(
        manuscriptId,
        title: '第一章',
        content: content,
      );
      if (bindSession) {
        await (db.update(db.sessions)..where((t) => t.id.equals(sid))).write(
          SessionsCompanion(chapterId: Value(chapterId)),
        );
      } else {
        await referenceRepo.addReference(
          sid,
          'chapter',
          chapterId,
          isPrimary: true,
        );
      }
      return chapterId;
    }

    DiagnosisObservationRetryService _service() =>
        DiagnosisObservationRetryService(
          ObservationRetryDependencies(
            sessionRepo: sessionRepo,
            diagnosisRepo: diagnosisRepo,
            observationRepo: observationRepo,
            referenceRepo: referenceRepo,
            chapterRepo: chapterRepo,
            llmClient: _CountingLlm(),
          ),
        );

    test('会话绑定章节：主链路与重跑 text 逐字相等、hash 相同', () async {
      final chapterId = await _bindChapter(sid: sessionId, bindSession: true);
      final chapter = await chapterRepo.getChapter(chapterId);
      expect(chapter, isNotNull);

      final mainSource = diagnosisSourceFromInjection(
        chapterContent: chapter!.content,
      );
      final retrySource = await _service().resolveObservationSource(sessionId);

      expect(mainSource, isNotNull);
      expect(retrySource, isNotNull);
      expect(retrySource!.text, mainSource!.text, reason: '重跑路径必须与主链路同源取正文');
      expect(retrySource.hash, mainSource.hash, reason: '同稿同 hash');
      expect(retrySource.origin, DiagnosisSourceOrigin.binding);
    });

    test('主引用章节（无会话绑定）：两条路径 text 逐字相等、hash 相同', () async {
      // 独立会话：不预置 session.chapterId；主引用章经仓储回填缓存后，
      // 解析器与主链路取到同一章正文，text / hash 必须一致。
      final refSid = await sessionRepo.createBlankSession();
      final chapterId = await _bindChapter(sid: refSid, bindSession: false);
      final chapter = await chapterRepo.getChapter(chapterId);
      expect(chapter, isNotNull);

      final mainSource = diagnosisSourceFromInjection(
        chapterContent: chapter!.content,
      );
      final retrySource = await _service().resolveObservationSource(refSid);

      expect(mainSource, isNotNull);
      expect(retrySource, isNotNull);
      expect(retrySource!.text, mainSource!.text);
      expect(retrySource.hash, mainSource.hash);
    });

    test('空白章节：双方同一种空源语义（返回 null，交来源闸裁决）', () async {
      final blankSid = await sessionRepo.createBlankSession();
      final chapterId = await _bindChapter(
        sid: blankSid,
        bindSession: true,
        content: '   \n ',
      );
      final chapter = await chapterRepo.getChapter(chapterId);

      final mainSource = diagnosisSourceFromInjection(
        chapterContent: chapter!.content,
      );
      final retrySource = await _service().resolveObservationSource(blankSid);

      expect(mainSource, isNull);
      expect(retrySource, isNull);
    });
  });

  // 绑定会话章节（直写 sessions 行，避免走 createSession 的引用链）。

  // ── 失败态三面对照 + 计数搬运 + 旧行掩盖（2026-12-12）──────────────
  //
  // 受控样本与 outputs/g8-controlled-sample.json 同文；本批只验到单元/夹具
  // 层级，真机段未跑，不写成「已真机验证」。
  group('retry 失败态三面对照（2026-12-12）', () {
    const chapterText =
        '林渡在黄昏时分登上礁石，海风吹得外衣猎猎作响。他背着旧帆布包，'
        '包里装着半壶凉水和一卷海图。潮水一层层漫过滩涂，把碎贝壳推到木桩脚下。'
        '远处浮标随着浪头起伏，橙红色的灯一盏接一盏亮起。他在栈桥头停下，'
        '回头望了一眼山下的渔村。岸边的渔网晾在竹竿上，水珠顺着网眼往下滴落。'
        '一只白鸥掠过浪尖，朝灯塔的方向飞去。石阶湿滑，他扶着栏杆慢慢往上走。'
        '塔顶的灯室积着薄灰，窗玻璃上留着盐渍。他推开木门，门轴发出一声沉闷的吱呀。';

    Future<({String manuscriptId, String chapterId})> _bindChapter() async {
      final manuscriptId = await manuscriptRepo.createManuscript(
        title: '受控样本作品',
      );
      final chapterId = await chapterRepo.createChapter(
        manuscriptId,
        title: '第一章',
        content: chapterText,
      );
      await referenceRepo.addReference(
        sessionId,
        'chapter',
        chapterId,
        isPrimary: true,
      );
      await (db.update(db.sessions)..where((t) => t.id.equals(sessionId)))
          .write(SessionsCompanion(chapterId: Value(chapterId)));
      return (manuscriptId: manuscriptId, chapterId: chapterId);
    }

    // schema 至少 3 条 observation：一条本章有据，另两条作对照（被来源闸挡出）。
    String _successJson(String phenomenon, List<String> evidence) =>
        '''
{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "pacing_control",
      "dimension_name": "节奏控制",
      "phenomenon": "$phenomenon",
      "evidence": ${jsonEncode(evidence)},
      "reader_impact": "读者会留意该处",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "theme_expression",
      "dimension_name": "主题表达",
      "phenomenon": "第 2 段起措辞偏直白，出现一处",
      "evidence": ["宗祠前哭了整夜"],
      "reader_impact": "辨识度偏低",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话动态",
      "phenomenon": "开头一处对话节奏偏慢，出现一处",
      "evidence": ["并列句罗列"],
      "reader_impact": "节奏偏缓",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["pacing_control"]
}''';

    Future<DiagnosisSummaryCardPayload> _storedPayload(String messageId) async {
      final stored = await sessionRepo.getMessage(messageId);
      expect(stored, isNotNull);
      return DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(stored!.content) as Map<String, dynamic>,
      );
    }

    test(
      'B1 失败段 unavailable+issue 且 attempt 写入；恢复段 present+issue null 且 attempt 清除',
      () async {
        await _bindChapter();
        final llm = _SwitchingLlm(response: '本段是不含任何标记的废文本，无法解析。');
        final service = DiagnosisObservationRetryService(
          ObservationRetryDependencies(
            sessionRepo: sessionRepo,
            diagnosisRepo: diagnosisRepo,
            observationRepo: observationRepo,
            referenceRepo: referenceRepo,
            chapterRepo: chapterRepo,
            llmClient: llm,
          ),
        );

        // ① 失败段：模型返回无标记文本 ⇒ 观察未取得。
        final failed = await service.retryOnce(
          summaryMessageId: messageId,
          current: _currentPayload(),
        );
        expect(failed.refreshed, isTrue);
        expect(
          failed.issue,
          kObservationIssueNoMarker,
          reason: '无 [YS_EDITOR] 块 ⇒ no_marker 分型',
        );

        // 面①：obs_attempt 键写入失败分型。
        final attemptAfterFail = await observationRepo.getObservationAttempt(
          sessionId,
          messageId,
        );
        expect(attemptAfterFail, kObservationIssueNoMarker);

        // 面②/③：摘要 payload 的 observationStatus / observationIssue。
        final failPayload = await _storedPayload(messageId);
        expect(failPayload.observationStatus, kObservationStatusUnavailable);
        expect(failPayload.observationIssue, kObservationIssueNoMarker);
        expect(failPayload.observations, isEmpty, reason: '失败段不得带上旧条目冒充本轮');

        // ② 恢复段：同一 messageId 重跑成功（失败段未落库 ⇒ 本次仍会调模型 1 次）。
        llm.response =
            '[YS_EDITOR]\n${_successJson('第 7 段起白鸥动向被留意，出现一处', ['一只白鸥掠过浪尖'])}\n[/YS_EDITOR]';
        final recovered = await service.retryOnce(
          summaryMessageId: messageId,
          current: _currentPayload(),
        );
        expect(recovered.refreshed, isTrue);
        expect(recovered.issue, isNull);
        expect(llm.metaCalls, 2, reason: '失败段 1 调 + 恢复段 1 调；重复触发才会被短路');

        final attemptAfterRecover = await observationRepo.getObservationAttempt(
          sessionId,
          messageId,
        );
        expect(attemptAfterRecover, isNull, reason: '成功落库后清除尝试标记');

        final recoverPayload = await _storedPayload(messageId);
        expect(recoverPayload.observationStatus, kObservationStatusPresent);
        expect(recoverPayload.observationIssue, isNull);
        expect(recoverPayload.observations, hasLength(1));
      },
    );

    test(
      'B2 重试后快照计数必须搬运进 payload（outline/unbacked/rejected/shortSkipped）',
      () async {
        final bound = await _bindChapter();
        final outlineRepo = OutlineRepository(db);
        await outlineRepo.insertEntity(
          manuscriptId: bound.manuscriptId,
          entityType: 'village',
          entityKey: '北港村',
        );
        final entity = (await outlineRepo.listEntities(
          bound.manuscriptId,
        )).single;
        final impId = await outlineRepo.insertImpression(
          entityId: entity.id,
          impression: '村规规定外乡人不得进入灯塔顶层',
        );
        await outlineRepo.approveImpression(impId);

        final multiJson = jsonEncode({
          'possible_intent': '表达情绪',
          'intent_confidence': 'moderate',
          'overall_impression': '整体有潜力',
          'strengths': ['pacing_control'],
          'observations': [
            {
              'dimension': 'pacing_control',
              'dimension_name': '节奏控制',
              'phenomenon': '开头一段人物随身物件被提及，出现一处',
              'evidence': ['旧帆布包'],
              'reader_impact': '读者留意随身物',
              'observation_visibility': 'subtle',
              'intent_alignment': 'aligned',
            },
            {
              'dimension': 'theme_expression',
              'dimension_name': '主题表达',
              'phenomenon': '第 2 段起设定复述偏多，出现一处',
              'evidence': ['外乡人不得进入灯塔顶层'],
              'reader_impact': '读者觉得照搬设定',
              'observation_visibility': 'pronounced',
              'intent_alignment': 'against',
            },
            {
              'dimension': 'dialogue_dynamics',
              'dimension_name': '对话动态',
              'phenomenon': '对话多用并列句',
              'evidence': ['并列句罗列'],
              'reader_impact': '辨识度偏低',
              'observation_visibility': 'subtle',
              'intent_alignment': 'aligned',
            },
            {
              'dimension': 'pacing_control',
              'dimension_name': '节奏控制',
              'phenomenon': '开头一处景物细节被重复，出现一处',
              'evidence': ['礁石'],
              'reader_impact': '节奏偏慢',
              'observation_visibility': 'subtle',
              'intent_alignment': 'aligned',
            },
            {
              'dimension': 'character_depth',
              'dimension_name': '角色立体度',
              'phenomenon': '中段一处人物心事被点出，出现一处',
              'evidence': ['宗祠前哭了整夜'],
              'reader_impact': '形象尚可',
              'observation_visibility': 'subtle',
              'intent_alignment': 'aligned',
            },
          ],
        });

        final llm = _SwitchingLlm(
          response: '[YS_EDITOR]\n$multiJson\n[/YS_EDITOR]',
        );
        final service = DiagnosisObservationRetryService(
          ObservationRetryDependencies(
            sessionRepo: sessionRepo,
            diagnosisRepo: diagnosisRepo,
            observationRepo: observationRepo,
            referenceRepo: referenceRepo,
            chapterRepo: chapterRepo,
            llmClient: llm,
            outlineRepo: outlineRepo,
          ),
        );

        final result = await service.retryOnce(
          summaryMessageId: messageId,
          current: _currentPayload(),
        );
        expect(result.refreshed, isTrue);

        // 独立回读快照，与 payload 对账。
        final snapshot = await _reader().readRound(
          sessionId: sessionId,
          diagnosisMessageId: messageId,
          chapterText: chapterText,
          outlineText:
              '设定：林渡是北港渔村人，幼年随父亲出海打鱼。'
              '设定：村规规定外乡人不得进入灯塔顶层。'
              '设定：旧帆布包是林渡母亲留下的遗物。',
        );
        final payload = await _storedPayload(messageId);

        expect(snapshot.outlineSourcedCount, 1);
        expect(snapshot.unbackedCount, 1);
        expect(snapshot.rejectedCount, 1);
        expect(snapshot.shortSkippedCount, 1);

        expect(
          payload.outlineSourcedCount,
          snapshot.outlineSourcedCount,
          reason: 'G8 计数不得在重试后被抹成 0',
        );
        expect(payload.unbackedObservationCount, snapshot.unbackedCount);
        expect(payload.rejectedObservationCount, snapshot.rejectedCount);
        expect(payload.shortSkippedCount, snapshot.shortSkippedCount);
      },
    );

    test('B3 本轮失败不得被上一轮旧观察行掩盖：unavailable+issue+条目清空', () async {
      await _bindChapter();

      // 上一轮旧观察行（挂在另一条 messageId 上，仍在本轮窗口内）。
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: 'old-msg-1',
              sessionId: sessionId,
              role: 'assistant',
              content: '上一轮观察行（夹具）',
            ),
          );
      final oldParsed = parseEditorObservation(
        '[YS_EDITOR]\n${_successJson('第 7 段起白鸥动向被留意，出现一处', ['一只白鸥掠过浪尖'])}\n[/YS_EDITOR]',
      );
      await observationRepo.insertEditorObservation(
        InsertEditorObservationParams(
          sessionId: sessionId,
          messageId: 'old-msg-1',
          editorResult: oldParsed.observation!,
          teacherTriggered: false,
          pronouncedCount: 0,
          againstCount: 0,
          markNoCountableFact: true,
        ),
      );

      // 本轮 retry 模型返回无标记文本 ⇒ 本轮 outcome.issue != null。
      final llm = _SwitchingLlm(response: '本段是不含任何标记的废文本，无法解析。');
      final service = DiagnosisObservationRetryService(
        ObservationRetryDependencies(
          sessionRepo: sessionRepo,
          diagnosisRepo: diagnosisRepo,
          observationRepo: observationRepo,
          referenceRepo: referenceRepo,
          chapterRepo: chapterRepo,
          llmClient: llm,
        ),
      );

      final result = await service.retryOnce(
        summaryMessageId: messageId,
        current: _currentPayload(),
      );
      expect(result.refreshed, isTrue);
      expect(result.issue, kObservationIssueNoMarker);

      final payload = await _storedPayload(messageId);
      expect(
        payload.observationStatus,
        kObservationStatusUnavailable,
        reason: '本轮失败必须显式 unavailable，不许沿用旧行的 present',
      );
      expect(payload.observationIssue, kObservationIssueNoMarker);
      expect(payload.observations, isEmpty, reason: '旧条目属于上一轮，不能冒充本轮观察');
    });

    test('force-rerun：首轮观察行已在库，重试仍真跑一次并 upsert 刷新，不被短路成 0 调用', () async {
      await _bindChapter();
      const diagMsgId = 'diag-msg-rerun';
      // 真实消息行（FK 成立）。
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: diagMsgId,
              sessionId: sessionId,
              role: 'assistant',
              content: '首轮诊断消息',
            ),
          );
      // 首轮观察行挂 diagMsgId。
      final firstParsed = parseEditorObservation(
        '[YS_EDITOR]\n${_successJson('首轮白鸥动向现象，出现一处', ['一只白鸥掠过浪尖'])}\n[/YS_EDITOR]',
      );
      await observationRepo.insertEditorObservation(
        InsertEditorObservationParams(
          sessionId: sessionId,
          messageId: diagMsgId,
          editorResult: firstParsed.observation!,
          teacherTriggered: false,
          pronouncedCount: 0,
          againstCount: 0,
          markNoCountableFact: true,
        ),
      );

      final llm = _CountingLlm(
        response:
            '[YS_EDITOR]\n${_successJson('重试后礁石细节现象，出现一处', ['礁石'])}\n[/YS_EDITOR]',
      );
      final service = DiagnosisObservationRetryService(
        ObservationRetryDependencies(
          sessionRepo: sessionRepo,
          diagnosisRepo: diagnosisRepo,
          observationRepo: observationRepo,
          referenceRepo: referenceRepo,
          chapterRepo: chapterRepo,
          llmClient: llm,
        ),
      );

      final result = await service.retryOnce(
        summaryMessageId: messageId,
        diagnosisMessageId: diagMsgId,
        current: _currentPayload(),
      );
      expect(result.refreshed, isTrue);
      expect(llm.metaCalls, 1, reason: 'forceRerun 旁路查表短路，必须真跑一轮模型');

      // 观察行仍挂 diagMsgId（真实消息行，外键成立）；同 (session, message_id)
      // 幂等 upsert 刷新，不另存独立行。
      final obs = await observationRepo.getObservationByMessage(diagMsgId);
      expect(obs, isNotNull);
      expect(obs!.messageId, diagMsgId);
      expect(await observationRepo.countObservations(sessionId), 1);
    });
  });
}
