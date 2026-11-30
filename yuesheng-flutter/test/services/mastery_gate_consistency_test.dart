// C156 Task 3：三条 mastered 写回路径必须共用同一证据门。
// 三臂各自使用独立内存库，防止前一臂毕业污染后一臂夹具。
import 'package:dio/dio.dart';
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
}
