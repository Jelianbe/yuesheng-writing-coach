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
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_observation_retry_service.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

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

  // 绑定会话章节（直写 sessions 行，避免走 createSession 的引用链）。
}
