// ─────────────────────────────────────────────────────────────
// diagnosis_entry_observation_test — T-20261207-11 AC1–AC6 覆盖
//
// AC1 正向：两轮诊断均不点快速观察，第二轮摘要卡无 kPlotAbsentKey，详情面板
//   出现剧情层分区；第一轮自动行不串到第二轮。
// AC2 负向-不阻断：观察调用强制抛错 ⇒ 诊断仍落摘要卡（A1 占位），无失败卡。
// AC3 负向-不重复写：同 messageId 两次触发 ⇒ 落库一行、第二次不计费。
// AC4 变异可红：触发点注释掉 ⇒ AC1 必红（实跑记录见施工回执）。
// AC5 成本可核：一次诊断内 Editor 模型调用 +1（fake 计数口径；token 口径见回执）。
// AC6 本轮多条合并：手动行 + 自动行取并集；按维度 + 现象去重，最近写入优先。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_entry_observation_service.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_injection_service.dart'
    show DiagnosisInjectionService;
import 'package:writingcoach/config/shared_constants.dart' show LlmConfig;
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show
        DiagnosisSummaryCardPayload,
        kObservationIssueError,
        kObservationIssueNoMarker,
        kObservationIssueNoSource,
        kObservationStatusPresent,
        kObservationStatusUnavailable;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/realtime_observation_service.dart'
    show kDiagnosisEntryObservationConstraint, kRealtimeObservationConstraint;
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart'
    show DiagnosisSummaryCard, kPlotAbsentKey, kPlotErrorKey;

// ── 夹具 ──────────────────────────────────────────────────────

/// 夹具 JSON。`evidence` 默认给一句**章正文里真有的**引文 —— 2026-12-11 起
/// 读取面多了「引文必须逐字落在本章正文里」硬门槛，用 `第3段` 这种
/// 非正文短语会让整条观察被挡下，用例就测不到自己本来要测的东西了。
String _editorJson(
  String dimension,
  String dimensionName,
  String phenomenon, {
  String evidence = '雨夜，主角独自走在长街上',
}) =>
    '''
{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "$dimension",
      "dimension_name": "$dimensionName",
      "phenomenon": "$phenomenon",
      "evidence": ["$evidence"],
      "reader_impact": "读者难以代入",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话动态",
      "phenomenon": "填充现象-对话节奏",
      "evidence": ["$evidence"],
      "reader_impact": "信息适中",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    },
    {
      "dimension": "character_depth",
      "dimension_name": "角色立体度",
      "phenomenon": "填充现象-人物层次",
      "evidence": ["$evidence"],
      "reader_impact": "形象尚可",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["$dimension"]
}''';

const _round1Phenomenon = '甲现象-人物被动，出现两处';
const _round2Phenomenon = '乙现象-节奏偏快，开头两段各一处';

String _diagnosisResp() =>
    '诊断完成。'
    '\n[YS_DIAGNOSIS]'
    '\n{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2",'
    '"evidence":[],"explanation":"测试"}],"suggested_actions":[],'
    '"confidence":0.8}'
    '\n[/YS_DIAGNOSIS]';

/// 计数 Fake LLM：覆盖非流式入口，记录调用次数与入参。
class _CountingLlm extends LlmClient {
  _CountingLlm({this.response, this.error, this.teacherPayload});

  final Exception? error;
  String? response;
  String? teacherPayload;
  int metaCalls = 0;
  int? lastMaxTokens;
  List<ChatMessage> captured = [];

  /// 教师流（streamChat）与观察尾（chatCompletionWithMeta）的调用先后，用于断言
  /// 批量路径里观察尾在教师流之后起步。
  final List<String> order = [];

  /// 观察调用闸门：非空时观察 LLM 在返回前先等闸门放行，用于验证主链不被阻塞。
  Completer<void>? observationGate;

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    order.add('observation');
    metaCalls++;
    lastMaxTokens = maxTokens;
    captured = messages;
    if (error != null) throw error!;
    if (observationGate != null) await observationGate!.future;
    return ChatCompletionResult(content: response ?? '', finishReason: 'stop');
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    order.add('teacher');
    if (teacherPayload != null) {
      callback(LlmStreamResponse(content: teacherPayload!, isDone: false));
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

/// 查表必抛的仓储：仅覆写 getObservationByMessage，其余方法走真实内存库。
class _ThrowingReadObservationRepo extends EditorObservationRepository {
  _ThrowingReadObservationRepo(AppDatabase db) : super(db);

  @override
  Future<EditorObservationRow?> getObservationByMessage(String messageId) =>
      Future.error(Exception('观察表读失败'));
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TeachingStateRepository stateRepo;
  late DiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;
  late EditorObservationRepository observationRepo;
  late TeacherSuggestionRepository teacherSuggestionRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    stateRepo = TeachingStateRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
    observationRepo = EditorObservationRepository(db);
    teacherSuggestionRepo = TeacherSuggestionRepository(db);
    sessionId = await sessionRepo.createBlankSession();
    await stateRepo.updatePhase(sessionId, TeachingPhase.p0Engage.value);
    await stateRepo.updateBeginnerLevel(
      sessionId,
      BeginnerLevel.n3Diagnose.value,
    );
  });

  tearDown(() async => db.close());

  // ── 仓储直插夹具（reader 级用例）──────────────────────────────

  Future<void> _insertMessage(String id) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            role: 'assistant',
            content: 'fixture',
          ),
        );
  }

  Future<void> _insertDiagnosis({
    required String messageId,
    required int ts,
  }) async {
    await db
        .into(db.diagnosisResults)
        .insert(
          DiagnosisResultsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: messageId,
            syndromes: const Value('[]'),
            suggestedActions: const Value('[]'),
            confidence: const Value(0.0),
            timestamp: Value(ts),
            createdAt: Value(ts),
          ),
        );
  }

  Future<void> _insertObservation({
    required String messageId,
    required int ts,
    required String dimension,
    required String phenomenon,
    String? dimensionName,
  }) async {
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
    await db
        .into(db.editorObservations)
        .insert(
          EditorObservationsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: messageId,
            possibleIntent: '表达情绪',
            intentConfidence: 'moderate',
            observations: jsonEncode([
              {
                'dimension': dimension,
                'dimension_name': dimensionName ?? '维度名',
                'phenomenon': phenomenon,
                'evidence': ['证据'],
                'reader_impact': '影响',
                'observation_visibility': 'subtle',
                'intent_alignment': 'aligned',
              },
            ]),
            overallImpression: '整体有潜力',
            timestamp: Value(ts),
            createdAt: Value(ts),
          ),
        );
  }

  // ── Handler 装配（对齐 diagnosis_commit_order_test）───────────

  DiagnosisCommitter _buildCommitter() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );

  DiagnosisFlowHandler _buildHandler(
    _CountingLlm llm, {
    EditorObservationRepository? obsRepo,
  }) => DiagnosisFlowHandler(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    teacherSuggestionRepo: teacherSuggestionRepo,
    llmClient: llm,
    messageInjector: MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: _buildCommitter(),
      material: const MaterialCapabilityImpl(),
    ),
    diagnosisCommitter: _buildCommitter(),
    diagnosis: const DiagnosisCapabilityImpl(),
    genUi: const GenUiParser(),
    editorObservationRepo: obsRepo ?? observationRepo,
  );

  Future<DiagnosisSummaryCardPayload?> _lastSummaryPayload() async {
    final msgs = await sessionRepo.listMessages(sessionId);
    final summary = msgs
        .where((m) => m.messageType == 'diagnosis_summary')
        .toList();
    if (summary.isEmpty) return null;
    return DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summary.last.content) as Map<String, dynamic>,
    );
  }

  test('AC1 长文链路无正文：不调观察模型、摘要卡落 no_source 而非 no_marker', () async {
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '长文无正文现象')}\n[/YS_EDITOR]',
    );
    final handler = _buildHandler(llm);
    await handler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: null,
    );
    // T-20261223-01：观察为异步尾任务，断言摘要卡前先等回填落定。
    await handler.pendingEntryObservation;

    final payload = await _lastSummaryPayload();
    expect(payload, isNotNull, reason: '诊断本身照常落摘要卡');
    // AC1/AC2：无正文 ⇒ unavailable + no_source，不得落成 no_marker。
    expect(payload!.observationStatus, kObservationStatusUnavailable);
    expect(payload.observationIssue, kObservationIssueNoSource);
    expect(payload.observationIssue, isNot(kObservationIssueNoMarker));
    // 长文链路没有章正文可观察，观察模型调用次数应为 0。
    expect(llm.metaCalls, 0, reason: '无正文不得发 Editor LLM 请求');
    expect(await observationRepo.countObservations(sessionId), 0);
  });

  // ── AC1/AC2（T-20261218-06）：无正文 ⇒ no_source 尝试，不调模型 ──────────

  test('AC1/AC2 materialText 为空：不调模型、落 no_source 尝试，不落 no_marker', () async {
    await _insertMessage('no-source-1');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '无正文现象')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final outcome = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'no-source-1',
      materialText: null,
    );

    expect(outcome.editorCalls, 0, reason: '无正文不得进入 Editor 模型调用');
    expect(llm.metaCalls, 0, reason: '无正文不得发任何 LLM 请求');
    expect(outcome.issue, kObservationIssueNoSource);
    expect(outcome.persisted, isFalse);
    // 尝试标记落库为 no_source，不得落成 no_marker。
    final attempt = await observationRepo.getObservationAttempt(
      sessionId,
      'no-source-1',
    );
    expect(attempt, kObservationIssueNoSource);
    expect(await observationRepo.countObservations(sessionId), 0);
  });

  test('AC1/AC2 空白正文同样归 no_source：editorCalls=0、无 LLM 调用', () async {
    await _insertMessage('no-source-2');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '空白正文现象')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final outcome = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'no-source-2',
      materialText: '   ',
    );

    expect(outcome.editorCalls, 0);
    expect(llm.metaCalls, 0);
    expect(outcome.issue, kObservationIssueNoSource);
  });

  // ── AC1 三源闸（T-20261218-06）：用户提示词在结构上不是候选源 ─────────

  group('AC1 resolveMaterialText 三源闸', () {
    test('有章正文 ⇒ 用章正文（整章全文不作优先）', () {
      expect(
        DiagnosisInjectionService.resolveMaterialText('本章正文', '整章全文'),
        '本章正文',
      );
    });

    test('无章正文、有整章全文 ⇒ 用整章全文', () {
      expect(
        DiagnosisInjectionService.resolveMaterialText(null, '整章全文'),
        '整章全文',
      );
      expect(
        DiagnosisInjectionService.resolveMaterialText('   ', '整章全文'),
        '整章全文',
      );
    });

    test('两源皆空 ⇒ null（绝不回退成用户提示词）', () {
      // 冒烟：13 字用户提示词「请诊断本章：第1章」在真机上被当成待观察文本；
      // 本函数签名不收 content ⇒ 该兜底路径在类型层面不可复现。
      expect(DiagnosisInjectionService.resolveMaterialText(null, null), isNull);
      expect(
        DiagnosisInjectionService.resolveMaterialText('', '  \n '),
        isNull,
      );
    });
  });

  // ── AC5 预算（T-20261218-07）：入口整章回退 8192、实时轻通道 8192 不动 ─────

  test('AC5 入口观察请求带 8192 预算；实时轻通道常量仍是 8192', () async {
    await _insertMessage('budget-1');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '预算现象')}\n[/YS_EDITOR]',
    );
    final outcome =
        await DiagnosisEntryObservationService(
          llmClient: llm,
          observationRepo: observationRepo,
        ).runOnce(
          sessionId: sessionId,
          messageId: 'budget-1',
          materialText: '第1段\n' * 200,
        );

    expect(outcome.editorCalls, 1);
    expect(
      llm.lastMaxTokens,
      LlmConfig.editorEntryObservationMaxTokens,
      reason: '入口整章观察须用独立预算',
    );
    expect(llm.lastMaxTokens, 8192);
    // 实时轻通道口径不动：常量与默认值仍是 8192。
    expect(LlmConfig.editorObservationMaxTokens, 8192);
    expect(
      LlmConfig.editorEntryObservationMaxTokens,
      LlmConfig.editorObservationMaxTokens,
    );
  });

  // ── AC3：同 messageId 两次触发，落库一行、第二次不计费 ──────────

  test('AC3 同 messageId 重复触发：落库仅一行，第二次不调用模型', () async {
    await _insertMessage('dup-1');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '重复现象')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final first = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'dup-1',
      materialText: '待观察正文',
    );
    final second = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'dup-1',
      materialText: '待观察正文',
    );

    expect(first.persisted, isTrue);
    expect(second.skipped, isTrue, reason: '查表短路，不得二次计费');
    expect(llm.metaCalls, 1, reason: '第二次不进入模型调用');
    expect(await observationRepo.countObservations(sessionId), 1);
  });

  // ── forceRerun：同 messageId 强制重跑，旁路查表短路（重试链路用）─────────

  test('forceRerun 同 messageId 第二次仍调模型并 upsert 刷新，落库仍一行', () async {
    await _insertMessage('rerun-1');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '强制重跑现象')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final first = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'rerun-1',
      materialText: '待观察正文',
    );
    final forced = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'rerun-1',
      materialText: '待观察正文',
      forceRerun: true,
    );

    expect(first.persisted, isTrue);
    expect(forced.persisted, isTrue, reason: '强制重跑应旁路查表、再落一轮');
    expect(llm.metaCalls, 2, reason: 'forceRerun 必须再调一次模型');
    // 同 (session, message_id) 幂等 upsert：不另存独立行，仍一行。
    expect(await observationRepo.countObservations(sessionId), 1);
  });

  test('forceRerun upsert 覆盖：只留本轮新值，旧现象不残留、不生成第二行', () async {
    await _insertMessage('rerun-2');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '旧现象-首轮出现两处')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final first = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'rerun-2',
      materialText: '待观察正文',
    );
    // 第二轮换成新现象后强制重跑（旁路查表短路）。
    llm.response =
        '[YS_EDITOR]\n${_editorJson('pacing_control', '节奏控制', '新现象-重跑出现一处')}\n[/YS_EDITOR]';
    final forced = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'rerun-2',
      materialText: '待观察正文',
      forceRerun: true,
    );

    expect(first.persisted, isTrue);
    expect(forced.persisted, isTrue);
    expect(llm.metaCalls, 2);
    expect(
      await observationRepo.countObservations(sessionId),
      1,
      reason: 'upsert 不另存第二行',
    );

    final row = await observationRepo.getObservationByMessage('rerun-2');
    expect(row, isNotNull);
    final obs = deserializeObservations(row!.observations) ?? const [];
    final phenomena = obs.map((o) => o.phenomenon).toList();
    expect(phenomena, contains('新现象-重跑出现一处'));
    expect(phenomena, isNot(contains('旧现象-首轮出现两处')), reason: '覆盖后旧内容不得残留');
  });

  // ── AC5：一次诊断内 Editor 调用 +1（fake 计数口径）─────────────

  test('AC5 单次入口观察进入一次 Editor 模型调用', () async {
    await _insertMessage('cost-1');
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '节奏控制', '成本口径现象，出现两处')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    final outcome = await svc.runOnce(
      sessionId: sessionId,
      messageId: 'cost-1',
      materialText: '待观察正文',
    );

    expect(outcome.editorCalls, 1);
    expect(llm.metaCalls, 1);
    // 轻通道约束 system 消息已附加（复用既有常量，零新增 prompt）。
    final systemContents = llm.captured
        .where((m) => m.role == 'system')
        .map((m) => m.content)
        .toList();
    expect(systemContents.length, 2);
    // T-20261210-08 必红 D：整章通道必须用新约束（可数事实三选一），
    // 不得再复用「一次只观察一个点」的轻观察约束。
    expect(
      systemContents.any(
        (c) => c.contains(kDiagnosisEntryObservationConstraint),
      ),
      isTrue,
      reason: '诊断入口必须下发整章观察约束',
    );
    expect(
      systemContents.any((c) => c == kRealtimeObservationConstraint),
      isFalse,
      reason: '诊断入口不得再复用轻观察约束',
    );
  });

  // ── AC2（服务级）：观察失败不上抛 ─────────────────────────────

  test('AC2 观察调用抛错：服务不抛出、不落库，诊断侧可继续收尾', () async {
    final llm = _CountingLlm(error: Exception('网络错误'));
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: observationRepo,
    );

    DiagnosisEntryObservationOutcome? outcome;
    Object? caught;
    try {
      outcome = await svc.runOnce(
        sessionId: sessionId,
        messageId: 'fail-1',
        materialText: '待观察正文',
      );
    } catch (e) {
      caught = e;
    }

    expect(caught, isNull, reason: '观察失败不得上抛连累诊断');
    expect(outcome!.persisted, isFalse);
    expect(await observationRepo.countObservations(sessionId), 0);
  });

  // ── AC2 复核补洞（服务级）：查表抛错也不得上抛、不进模型、不落库 ──

  test('AC2 查表抛错：runOnce 不上抛、persisted=false、editorCalls=0、落库 0 行', () async {
    final throwingRepo = _ThrowingReadObservationRepo(db);
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '节奏控制', '查表抛错现象')}\n[/YS_EDITOR]',
    );
    final svc = DiagnosisEntryObservationService(
      llmClient: llm,
      observationRepo: throwingRepo,
    );

    DiagnosisEntryObservationOutcome? outcome;
    Object? caught;
    try {
      outcome = await svc.runOnce(
        sessionId: sessionId,
        messageId: 'read-fail-1',
        materialText: '待观察正文',
      );
    } catch (e) {
      caught = e;
    }

    expect(caught, isNull, reason: '查表抛错不得上抛连累诊断');
    expect(outcome!.persisted, isFalse);
    expect(outcome.editorCalls, 0);
    expect(llm.metaCalls, 0, reason: '查表阶段即失败，不得进入模型调用');
    expect(await observationRepo.countObservations(sessionId), 0);
  });

  // ── AC6：本轮多条合并 + 维度/现象去重（最近优先）────────────────

  test('AC6 手动行 + 自动行取并集；同维度同现象去重保留最近写入', () async {
    await _insertDiagnosis(messageId: 'd1', ts: 100);
    await _insertDiagnosis(messageId: 'd2', ts: 200);
    // 第一轮自动行（绑定 d1）：时间落在第二轮窗口内，但按归属排除。
    await _insertObservation(
      messageId: 'd1',
      ts: 101,
      dimension: 'character_agency',
      dimensionName: '人物能动性',
      phenomenon: _round1Phenomenon,
    );
    // 第二轮窗口：旧重复行（同键，较早）+ 手动行 + 本轮自动行。
    await _insertObservation(
      messageId: 'manual-old',
      ts: 120,
      dimension: 'pacing_control',
      dimensionName: '节奏控制',
      phenomenon: '乙现象-节奏偏快，开头两段各一处',
    );
    await _insertObservation(
      messageId: 'manual-1',
      ts: 150,
      dimension: 'conflict_dynamics',
      dimensionName: '冲突动态',
      phenomenon: '丙现象-冲突偏弱，出现两处',
    );
    await _insertObservation(
      messageId: 'd2',
      ts: 201,
      dimension: 'pacing_control',
      dimensionName: '节奏控制',
      phenomenon: '乙现象-节奏偏快，开头两段各一处',
    );

    final reader = SummaryObservationReader(
      observationRepo: observationRepo,
      diagnosisRepo: diagnosisRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd2',
    );

    expect(snap.hasData, isTrue);
    final phenomena = snap.items.map((o) => o.phenomenon).toList();
    // 并集：节奏（乙）+ 冲突（丙）；第一轮自动行（甲）不得串入。
    expect(phenomena, contains('乙现象-节奏偏快，开头两段各一处'));
    expect(phenomena, contains('丙现象-冲突偏弱，出现两处'));
    expect(phenomena, isNot(contains(_round1Phenomenon)));
    // 同键去重：乙只留一条。
    expect(phenomena.where((p) => p == '乙现象-节奏偏快，开头两段各一处').length, 1);
  });

  // ── AC1（Handler 级）：两轮诊断，第二轮摘要卡 / 详情面板有剧情层 ──

  testWidgets('AC1 两轮诊断不点快速观察：第二轮无占位空态，详情面板出剧情层', (tester) async {
    final llm1 = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', _round1Phenomenon)}\n[/YS_EDITOR]',
    );
    final handler1 = _buildHandler(llm1);
    await handler1.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: '第一轮正文：雨夜，主角独自走在长街上。',
    );
    await handler1.pendingEntryObservation;

    final llm2 = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '节奏控制', _round2Phenomenon, evidence: '茶楼里，两人对话推进得很快')}\n[/YS_EDITOR]',
    );
    final handler2 = _buildHandler(llm2);
    await handler2.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: '第二轮正文：茶楼里，两人对话推进得很快。',
    );
    await handler2.pendingEntryObservation;

    final payload = await _lastSummaryPayload();
    expect(payload, isNotNull, reason: '第二轮诊断必须落摘要卡');
    expect(payload!.observationStatus, kObservationStatusPresent);
    expect(payload.observations, isNotEmpty);
    expect(
      payload.observations.any((o) => o.phenomenon == _round2Phenomenon),
      isTrue,
    );
    expect(
      payload.observations.any((o) => o.phenomenon == _round1Phenomenon),
      isFalse,
      reason: '第一轮自动行不得串到第二轮摘要卡',
    );

    // 摘要卡：不得出现 absent 占位 Key。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiagnosisSummaryCard(payload: payload)),
      ),
    );
    expect(find.byKey(kPlotAbsentKey), findsNothing);

    // 详情面板：必须出现「剧情层 · 叙事怎么走的」分区。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  showDiagnosisDetailSheet(context, payload: payload),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(kLayerPlot), findsOneWidget);
    expect(find.textContaining(kLayerPlotNote), findsOneWidget);
  });

  // ── AC2（Handler 级）：观察抛错不阻断，摘要卡走 A1 占位 ──────────

  testWidgets('AC2 观察调用抛错：诊断仍落摘要卡（absent 占位），无失败卡', (tester) async {
    final llm = _CountingLlm(error: Exception('观察链路网络错误'));
    final handler = _buildHandler(llm);
    await handler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: '待观察正文。',
    );
    await handler.pendingEntryObservation;

    final msgs = await sessionRepo.listMessages(sessionId);
    final summaries = msgs.where((m) => m.messageType == 'diagnosis_summary');
    expect(summaries, isNotEmpty, reason: '诊断本身必须成功收尾并落摘要卡');
    expect(
      msgs.where((m) => m.messageType == 'diagnosis_failed'),
      isEmpty,
      reason: '观察失败不得产生失败卡',
    );

    final payload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaries.last.content) as Map<String, dynamic>,
    );
    // T-20261208-06：观察调用失败 ⇒ unavailable + error 分型（不再是 absent 旧义）。
    expect(payload.observationStatus, kObservationStatusUnavailable);
    expect(payload.observationIssue, kObservationIssueError);
    expect(payload.observations, isEmpty);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DiagnosisSummaryCard(payload: payload)),
      ),
    );
    expect(find.byKey(kPlotErrorKey), findsOneWidget);
  });

  // ── AC2 复核补洞（Handler 级）：查表抛错不截断诊断落库序列 ──────────

  testWidgets('AC2 查表抛错：诊断仍落摘要卡（absent 占位），无失败卡', (tester) async {
    final throwingRepo = _ThrowingReadObservationRepo(db);
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('pacing_control', '节奏控制', '查表抛错现象')}\n[/YS_EDITOR]',
    );
    final handler = _buildHandler(llm, obsRepo: throwingRepo);
    await handler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: '待观察正文。',
    );
    await handler.pendingEntryObservation;

    final msgs = await sessionRepo.listMessages(sessionId);
    final summaries = msgs.where((m) => m.messageType == 'diagnosis_summary');
    expect(summaries, isNotEmpty, reason: '查表抛错不得跳过摘要卡落库');
    expect(
      msgs.where((m) => m.messageType == 'diagnosis_failed'),
      isEmpty,
      reason: '查表抛错不得产生失败卡',
    );
    final payload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(summaries.last.content) as Map<String, dynamic>,
    );
    // T-20261208-06：查表/链路异常 ⇒ unavailable + error 分型。
    expect(payload.observationStatus, kObservationStatusUnavailable);
    expect(payload.observationIssue, kObservationIssueError);
    expect(payload.observations, isEmpty);
    expect(llm.metaCalls, 0, reason: '查表阶段即失败，不得进入模型调用');
  });

  // ── T-20261223-01：主链不等观察（异步时序序）──────────────────────

  test('主链不等观察：观察在途时诊断序列已收尾落卡，放行后回填翻 present', () async {
    final gate = Completer<void>();
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '时序现象，出现两处')}\n[/YS_EDITOR]',
    )..observationGate = gate;
    final handler = _buildHandler(llm);

    // 观察被闸门挡住；若主链仍 await 观察，本调用会一直挂住（测试超时即红）。
    await handler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: _diagnosisResp(),
      chapterContent: '时序正文：雨夜，主角独自走在长街上。',
    );

    // 主链返回时：摘要卡行已落（观察在途中的快照），尾任务 Future 已挂载未完成。
    final midPayload = await _lastSummaryPayload();
    expect(midPayload, isNotNull, reason: '主链收尾不得被观察阻塞');
    expect(handler.pendingEntryObservation, isNotNull);
    expect(await observationRepo.countObservations(sessionId), 0);

    // 放行观察，回填落定后剧情层翻 present。
    gate.complete();
    await handler.pendingEntryObservation;

    final payload = await _lastSummaryPayload();
    expect(payload, isNotNull);
    expect(payload!.observationStatus, kObservationStatusPresent);
    expect(await observationRepo.countObservations(sessionId), 1);
  });

  // ── 批量路径：观察尾后置到教师流之后（避免观察尾抢全局闸门导致教师流降级）──

  test('批量路径 deferEntryObservation：教师流先触发，观察尾在其后起步且照常落库', () async {
    const diagnosisWithP002 =
        '诊断完成。\n[YS_DIAGNOSIS]\n{"syndromes":[{"syndrome_id":"P002",'
        '"name":"信息倾泻","severity":"L2","evidence":["雨夜，主角独自走在长街上"],'
        '"explanation":"测试"}],"suggested_actions":[],"confidence":0.8}\n[/YS_DIAGNOSIS]';
    const teacherPayload =
        '[YS_TEACHER]{"teaching_decision":"train","teaching_reason":"设定成块交代",'
        '"natural_language":"设定别硬塞，借角色行动带出来。",'
        '"training_task":{"target_syndrome_id":"P002","target_dimension":null,'
        '"task_type":"rewrite","task_description":"用角色行动带出设定",'
        '"difficulty":"medium","evaluation_criteria":["设定通过行动引出"]}}'
        '[/YS_TEACHER]';
    final llm = _CountingLlm(
      response:
          '[YS_EDITOR]\n${_editorJson('character_agency', '人物能动性', '后置尾任务现象，出现两处')}\n[/YS_EDITOR]',
      teacherPayload: teacherPayload,
    );
    final handler = _buildHandler(llm);

    await handler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: diagnosisWithP002,
      chapterContent: '待观察正文：雨夜，主角独自走在长街上。',
      deferEntryObservation: true,
    );

    expect(llm.order.contains('teacher'), isTrue, reason: '教师建议流仍须触发，不许被观察尾挤掉');
    expect(handler.pendingEntryObservation, isNotNull);

    // 教师建议卡在教师流内落库（train 档 + 训练任务 ⇒ 写 teacher_suggestion）。
    final suggestions = await teacherSuggestionRepo.getActiveSuggestions(
      sessionId,
    );
    expect(suggestions.length, 1, reason: '批量路径每章教师建议卡必须落一行');
    expect(suggestions.first.taskType, 'rewrite');
    expect(suggestions.first.difficulty, 'medium');

    // 观察尾照常跑完并落库，后置不得吞掉观察回填。
    await handler.pendingEntryObservation;
    expect(await observationRepo.countObservations(sessionId), 1);
    // 教师流先于观察尾起步，顺序不能颠倒（观察尾不得抢在教师前面占闸门）。
    expect(
      llm.order.indexOf('teacher'),
      lessThan(llm.order.indexOf('observation')),
      reason: '观察尾必须在教师流之后起步，不能抢在教师前面占闸门',
    );
  });
}
