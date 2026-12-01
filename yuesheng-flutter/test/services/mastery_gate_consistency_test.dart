// C156 Task 3：三条 mastered 写回路径必须共用同一证据门。
// 三臂各自使用独立内存库，防止前一臂毕业污染后一臂夹具。
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/evaluation_service.dart';
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

const lowAssessment = TrainingSelfAssessment(
  confidenceRating: 2,
  explanationText: '因为主语要明确。我删掉了情绪词。',
  transferText: '换成对话我会先写动作。',
);

const highAssessment = TrainingSelfAssessment(
  confidenceRating: 5,
  explanationText: '因为主语要明确。我删掉了情绪词。',
  transferText: '换成对话我会先写动作。',
);

class _UnusedLlmClient extends LlmClient {
  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async => fail('训练反馈路径不应调用 LLM');
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late DiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;
  late TrainingResultRepository trainingRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
    trainingRepo = TrainingResultRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() async => db.close());

  Future<void> seedMasteredCandidate({
    String teachingState = 'consolidating',
  }) async {
    final msgId = await sessionRepo.addMessage(
      sessionId,
      'assistant',
      '诊断内容',
      messageType: 'diagnosis_result',
    );
    await diagnosisRepo.commitDiagnosis(
      DiagnosisInput(
        sessionId: sessionId,
        messageId: msgId,
        syndromes: const [
          {'syndrome_id': 's1', 'name': '叙事含糊', 'severity': 'L2'},
        ],
        suggestedActions: const [],
        confidence: 0.8,
      ),
    );
    await diagnosisRepo.updateTeachingState(sessionId, 's1', teachingState);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var ts = now - 5000;
    for (final severity in ['L3', 'L2', 'L1', 'L1', 'L1']) {
      await studentModelRepo.appendTeachingHistory(sessionId, {
        'type': 'diagnosis',
        'syndromes': ['s1'],
        'maxSeverity': severity,
        'timestamp': ts++,
        'sessionId': sessionId,
      });
    }
    for (var i = 0; i < 5; i++) {
      await studentModelRepo.appendTeachingHistory(sessionId, {
        'type': 'training',
        'syndromeId': 's1',
        'result': 'passed',
        'timestamp': now + i,
      });
    }
  }

  Future<void> seedAssessmentRow(TrainingSelfAssessment? selfAssessment) async {
    await trainingRepo.insertTrainingResult(
      InsertTrainingResultParams(
        sessionId: sessionId,
        syndromeId: 's1',
        taskType: 'rewrite',
        userContent: '作答',
        result: 'passed',
        selfAssessment: selfAssessment,
      ),
    );
  }

  Future<void> seedLowAssessmentRow() => seedAssessmentRow(lowAssessment);

  // T-20261201-01 多会话红测夹具：把一行 TR 落到指定会话，并用真实 DB 更新
  // created_at 到绝对时间戳（nowSec 秒级粒度会让两次连续 insert 同秒并列，
  // 导致 orderBy createdAt desc 的 latest 不确定 ⇒ 这里显式钉死 t1<t2）。
  // 全程真实内存 DB + 真实仓储；不 mock、不 sleep。
  Future<void> insertRowAt({
    required String targetSessionId,
    required int createdAt,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    final id = await trainingRepo.insertTrainingResult(
      InsertTrainingResultParams(
        sessionId: targetSessionId,
        syndromeId: 's1',
        taskType: 'rewrite',
        userContent: '作答',
        result: 'passed',
        selfAssessment: selfAssessment,
      ),
    );
    await (db.update(db.trainingResults)..where((t) => t.id.equals(id))).write(
      TrainingResultsCompanion(createdAt: Value(createdAt)),
    );
  }

  Future<List<ActiveProblemView>> activeS1() async {
    final active = await diagnosisRepo.listActiveProblems(sessionId);
    return active.where((p) => p.syndromeId == 's1').toList();
  }

  Future<void> expectStillConsolidating() async {
    final active = await diagnosisRepo.listActiveProblems(sessionId);
    final s1 = active.where((p) => p.syndromeId == 's1');
    expect(s1, hasLength(1), reason: '低分自评不得解锁 s1');
    expect(s1.single.teachingState, 'consolidating');
  }

  DiagnosisCommitter buildCommitter() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );

  MessageInjector buildInjector() => MessageInjector(
    sessionRepo: sessionRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    diagnosisCommitter: buildCommitter(),
    material: const MaterialCapabilityImpl(),
    trainingResultRepo: trainingRepo,
  );

  DiagnosisFlowHandler buildHandler() => DiagnosisFlowHandler(
    sessionRepo: sessionRepo,
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    teacherSuggestionRepo: TeacherSuggestionRepository(db),
    llmClient: _UnusedLlmClient(),
    diagnosisCommitter: buildCommitter(),
    messageInjector: buildInjector(),
    diagnosis: const DiagnosisCapabilityImpl(),
    genUi: const GenUiParser(),
    trainingResultRepo: trainingRepo,
  );

  SendMessageCallbacks callbacks() => SendMessageCallbacks(
    onStream: (_) {},
    onComplete: (_, _) {},
    onError: (_) {},
  );

  Future<void> driveTrainingRound() async {
    await buildHandler().handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '这次改得还是太急。',
      userContent: '他攥紧拳头。',
      trainingSyndromeId: 's1',
      activeProblems: await diagnosisRepo.listActiveProblems(sessionId),
      callbacks: callbacks(),
      trainingResult: TrainingResult.passed,
      selfAssessment: lowAssessment,
    );
  }

  Future<List<ChatMessage>> injectTrainingContext({
    required TeachingSubphase? currentSubphase,
  }) async {
    final messages = <ChatMessage>[];
    await buildInjector().injectDiagnosisLock(
      sessionId: sessionId,
      content: '提交训练作答',
      activeProblems: await diagnosisRepo.listActiveProblems(sessionId),
      currentSubphase: currentSubphase,
      beginnerLevel: null,
      messages: messages,
      markStage: (_) {},
      trainingSyndromeId: 's1',
    );
    return messages;
  }

  test(
    'MessageInjector 非 feedback 轮：低分 latest TR 不得 mastered/resolved',
    () async {
      await seedMasteredCandidate();
      await seedLowAssessmentRow();
      final messages = <ChatMessage>[];

      await buildInjector().injectDiagnosisLock(
        sessionId: sessionId,
        content: '继续训练',
        activeProblems: await diagnosisRepo.listActiveProblems(sessionId),
        currentSubphase: null,
        beginnerLevel: null,
        messages: messages,
        markStage: (_) {},
        trainingSyndromeId: 's1',
      );

      await expectStillConsolidating();
    },
  );

  test('EvaluationService：低分 latest TR 不得 mastered/resolved', () async {
    await seedMasteredCandidate();
    await seedLowAssessmentRow();

    await EvaluationService(
      diagnosisRepo,
      studentModelRepo,
      trainingRepo,
    ).computeRoundEvaluation(sessionId, 0);

    await expectStillConsolidating();
  });

  test('DiagnosisFlowHandler：本轮低分自评随 TR 落库后拦截重评估', () async {
    await seedMasteredCandidate();

    await driveTrainingRound();

    await expectStillConsolidating();
    final rows = await trainingRepo.queryBySyndrome('s1');
    expect(rows, hasLength(1));
    expect(rows.single.confidenceRating, 2);
    expect(rows.single.explanationText, lowAssessment.explanationText);
    expect(rows.single.transferText, lowAssessment.transferText);
  });

  test('MessageInjector feedback 轮：发送前不做 mastery 持久化', () async {
    await seedMasteredCandidate();
    await seedLowAssessmentRow();
    final messages = <ChatMessage>[];

    await buildInjector().injectDiagnosisLock(
      sessionId: sessionId,
      content: '提交训练作答',
      activeProblems: await diagnosisRepo.listActiveProblems(sessionId),
      currentSubphase: TeachingSubphase.feedback,
      beginnerLevel: null,
      messages: messages,
      markStage: (_) {},
      trainingSyndromeId: 's1',
    );

    await expectStillConsolidating();
    expect(messages, isNotEmpty, reason: '仍应构建并注入训练上下文');
  });

  test('MessageInjector feedback 轮：高自评放行 gate 仍不得提前 mastered', () async {
    await seedMasteredCandidate();
    await seedAssessmentRow(highAssessment);
    expect(
      await MasteryGate(trainingRepo).canMaster(sessionId, 's1'),
      isTrue,
      reason: '夹具必须证明 mastery gate 本身会放行',
    );

    final messages = await injectTrainingContext(
      currentSubphase: TeachingSubphase.feedback,
    );

    final active = await activeS1();
    expect(active, hasLength(1), reason: '高自评 feedback 不得提前解锁 s1');
    expect(active.single.teachingState, 'consolidating');
    expect(messages, isNotEmpty, reason: '仍应构建并注入训练上下文');
  });

  test('MessageInjector feedback 轮：非 mastered 迁移仍须写回', () async {
    await seedMasteredCandidate(teachingState: 'identified');

    await injectTrainingContext(currentSubphase: null);
    final inProgress = await activeS1();
    expect(inProgress.single.teachingState, 'in_progress');

    await injectTrainingContext(currentSubphase: TeachingSubphase.feedback);
    final consolidating = await activeS1();
    expect(consolidating, hasLength(1));
    expect(
      consolidating.single.teachingState,
      'consolidating',
      reason: 'feedback 只跳 mastery，不得误跳其他 FSM 迁移',
    );
  });

  // ── T-20261201-01 / ADR-0016 AC1 多会话红测 ──────────────────
  // 反例 A · 假掌握放行：本会话 A 低分(t1)，他会话 B 高分(t2>t1)。
  // 正解：canMaster(A) 看本会话低分行 ⇒ false。
  // 当前实现 bug：queryBySyndrome 取全库 latest（B 高分）⇒ true ⇒ 本断言变红。
  test('[T-20261201-01] 反例A：本会话低分不得因他会话高分最新行被放行', () async {
    final sessionA = sessionId;
    final sessionB = await sessionRepo.createBlankSession(title: '会话B');
    final t1 = 1_700_000_000;
    final t2 = t1 + 100;
    await insertRowAt(
      targetSessionId: sessionA,
      createdAt: t1,
      selfAssessment: lowAssessment,
    );
    await insertRowAt(
      targetSessionId: sessionB,
      createdAt: t2,
      selfAssessment: highAssessment,
    );

    // 阳性对照（证明夹具鉴别力）：全库 latest 确实是 B 的高分行，
    // 否则本用例即使红也不是「读到跨会话行」这一红因。
    final allRows = await trainingRepo.queryBySyndrome('s1');
    expect(allRows, hasLength(2), reason: '夹具前提：两会话各落一行');
    final globalLatest = await trainingRepo.queryBySyndrome('s1', limit: 1);
    expect(
      globalLatest.single.sessionId,
      sessionB,
      reason: '夹具前提：全库 latest 必须是 B 会话行（t2>t1），否则不触发跨会话污染',
    );
    expect(
      globalLatest.single.confidenceRating,
      5,
      reason: '夹具前提：latest 为高分自评',
    );

    expect(
      await MasteryGate(trainingRepo).canMaster(sessionA, 's1'),
      isFalse,
      reason: '会话级证据隔离：A 本会话只有低分自评(t1)，不得因 B 会话高分最新行(t2)被判 mastered',
    );
  });

  // 反例 B · 误拦截：本会话 B 三列皆空(t1，应放行)，他会话 A 低分自评(t2>t1)。
  // 正解：canMaster(B) 看本会话「无自评」⇒ true（mastery_gate.dart:35-37）。
  // 当前实现 bug：queryBySyndrome 取全库 latest（A 低分）⇒ false ⇒ 本断言变红。
  test('[T-20261201-01] 反例B：本会话无自评不得因他会话低分最新行被拦截', () async {
    final sessionB = sessionId;
    final sessionA = await sessionRepo.createBlankSession(title: '会话A');
    final t1 = 1_700_000_000;
    final t2 = t1 + 100;
    await insertRowAt(
      targetSessionId: sessionB,
      createdAt: t1,
      selfAssessment: null,
    );
    await insertRowAt(
      targetSessionId: sessionA,
      createdAt: t2,
      selfAssessment: lowAssessment,
    );

    final allRows = await trainingRepo.queryBySyndrome('s1');
    expect(allRows, hasLength(2), reason: '夹具前提：两会话各落一行');
    final globalLatest = await trainingRepo.queryBySyndrome('s1', limit: 1);
    expect(
      globalLatest.single.sessionId,
      sessionA,
      reason: '夹具前提：全库 latest 必须是 A 会话低分行（t2>t1）',
    );
    expect(
      globalLatest.single.confidenceRating,
      2,
      reason: '夹具前提：latest 为低分自评',
    );

    expect(
      await MasteryGate(trainingRepo).canMaster(sessionB, 's1'),
      isTrue,
      reason: '会话级证据隔离：B 本会话无自评三列（应放行），不得因 A 会话低分最新行被误拦截',
    );
  });
}
