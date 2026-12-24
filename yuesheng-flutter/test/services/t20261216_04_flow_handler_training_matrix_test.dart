// ─────────────────────────────────────────────────────────────
// T-20261215-04 批 3 · diagnosis_flow_handler 抽离等价值矩阵
//
// 被测搬出块：
//   A · 训练反馈簇 → DiagnosisTrainingFeedback（宿主 handleTrainingResult 薄委派）
//   B · 卡片/画像/建议 → DiagnosisCardPersistence
//
// 口径：同批施工前先跑原实现（本文件在施工后同夹具重跑，读数与既有
// training_result_persistence_test 一致）+ 逐字段断言；全部为手写期望，不复制实现。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals, unnecessary_underscores

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/contracts/genui_capability.dart'
    show GenUiComponent;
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
import 'package:writingcoach/services/diagnosis_card_persistence.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_drop_log.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/diagnosis_training_feedback.dart';
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/teacher_validator.dart';
import 'package:writingcoach/types/teaching_types.dart';

class _UnusedLlmClient extends LlmClient {
  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    fail('训练反馈路径不应发起 LLM 调用');
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TrainingResultRepository trainingRepo;
  late StudentModelRepository studentRepo;
  late TeacherSuggestionRepository suggestionRepo;
  late TeachingStateRepository stateRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    trainingRepo = TrainingResultRepository(db);
    studentRepo = StudentModelRepository(db);
    suggestionRepo = TeacherSuggestionRepository(db);
    stateRepo = TeachingStateRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() async => db.close());

  DiagnosisCommitter committer() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: studentRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );

  MessageInjector injector() => MessageInjector(
    sessionRepo: sessionRepo,
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: studentRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    diagnosisCommitter: committer(),
    material: const MaterialCapabilityImpl(),
  );

  DiagnosisFlowHandler buildHandler({bool withTrainingResultRepo = true}) {
    return DiagnosisFlowHandler(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: studentRepo,
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      teacherSuggestionRepo: suggestionRepo,
      llmClient: _UnusedLlmClient(),
      diagnosisCommitter: committer(),
      messageInjector: injector(),
      diagnosis: const DiagnosisCapabilityImpl(),
      genUi: const GenUiParser(),
      trainingResultRepo: withTrainingResultRepo ? trainingRepo : null,
    );
  }

  SendMessageCallbacks cb({void Function(TrainingResult)? onResult}) =>
      SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (_, __) {},
        onError: (_) {},
        onTrainingResult: onResult,
      );

  Future<String?> readSubphase() async {
    final row = await (db.select(
      db.teachingState,
    )..where((t) => t.sessionId.equals(sessionId))).getSingleOrNull();
    return row?.currentSubphase;
  }

  group('A · DiagnosisTrainingFeedback（宿主薄委派）', () {
    test('#M01 早退：非 feedback 子阶段 ⇒ 零落库/零回调/子阶段不动', () async {
      await stateRepo.updateSubphase(
        sessionId,
        TeachingSubphase.feedback.value,
      );
      final handler = buildHandler();
      var calls = 0;
      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.practice,
        displayContent: '本次练习未达标，请重写第二段。',
        userContent: '他攥紧拳头，指节发白。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: cb(onResult: (_) => calls++),
        trainingResult: TrainingResult.passed,
      );
      expect(await trainingRepo.queryBySession(sessionId), isEmpty);
      expect(await studentRepo.getTeachingHistory(sessionId), isEmpty);
      expect(calls, 0);
      expect(
        await readSubphase(),
        TeachingSubphase.feedback.value,
        reason: '早退不得重置子阶段',
      );
    });

    test('#M02 协议优先：TH 字段 + TR 字段 + 回调 + 子阶段复位', () async {
      await stateRepo.updateSubphase(
        sessionId,
        TeachingSubphase.feedback.value,
      );
      final handler = buildHandler();
      TrainingResult? got;
      var calls = 0;
      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.feedback,
        displayContent: '这次改得还是太急。',
        userContent: '他攥紧拳头，指节发白。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: cb(
          onResult: (r) {
            calls++;
            got = r;
          },
        ),
        trainingResult: TrainingResult.partial,
        selfAssessment: const TrainingSelfAssessment(
          confidenceRating: 4,
          explanationText: '因为主语要明确。',
          transferText: '换成对话我会先写动作。',
          userRating: 'good',
        ),
      );

      final th = await studentRepo.getTeachingHistory(sessionId);
      expect(th, hasLength(1));
      expect(th.single['type'], 'training');
      expect(th.single['syndromeId'], 'P001');
      expect(th.single['result'], 'partial');
      expect(th.single['sessionId'], sessionId);
      expect(th.single['timestamp'], isA<int>());
      expect((th.single['timestamp'] as int) > 0, isTrue);

      final rows = await trainingRepo.queryBySession(sessionId);
      expect(rows, hasLength(1));
      final r = rows.single;
      expect(r.syndromeId, 'P001');
      expect(r.result, 'partial');
      expect(r.userContent, '他攥紧拳头，指节发白。');
      expect(r.taskType, 'rewrite');
      expect(r.suggestionId, isNull);
      expect(r.confidenceRating, 4);
      expect(r.explanationText, '因为主语要明确。');
      expect(r.transferText, '换成对话我会先写动作。');
      expect(r.userRating, 'good');

      expect(calls, 1);
      expect(got, TrainingResult.partial);
      expect(await readSubphase(), isNull);
    });

    test(
      '#M03 回退关键词表：trainingResult=null ⇒ parseTrainingResult 命中 failed',
      () async {
        final handler = buildHandler();
        await handler.handleTrainingResult(
          sessionId: sessionId,
          currentSubphase: TeachingSubphase.feedback,
          displayContent: '本次练习未达标，请重写第二段。',
          userContent: '他很生气。',
          trainingSyndromeId: 'P001',
          activeProblems: const [],
          callbacks: cb(),
          trainingResult: null,
        );
        final rows = await trainingRepo.queryBySession(sessionId);
        expect(rows, hasLength(1));
        expect(rows.single.result, 'failed');
      },
    );

    test('#M04 解析为 null：TrainingDropTrace 计数 + 不回调 + 子阶段复位', () async {
      TrainingDropTrace.reset();
      addTearDown(TrainingDropTrace.reset);
      await stateRepo.updateSubphase(
        sessionId,
        TeachingSubphase.feedback.value,
      );
      final handler = buildHandler();
      var calls = 0;
      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.feedback,
        displayContent: '我们接着聊聊下一段怎么改。',
        userContent: '他很生气。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: cb(onResult: (_) => calls++),
        trainingResult: null,
      );
      expect(TrainingDropTrace.counters[TrainingDropTrace.twoTierNull], 1);
      expect(calls, 0);
      expect(await trainingRepo.queryBySession(sessionId), isEmpty);
      expect(await readSubphase(), isNull);
    });

    test(
      '#M05 suggestion 追溯：active 建议存在 ⇒ suggestionId 与 taskType 取该建议',
      () async {
        final mid = await sessionRepo.addMessage(
          sessionId,
          'assistant',
          '诊断结果',
        );
        final sid = await suggestionRepo.insertTeacherSuggestion(
          InsertTeacherSuggestionParams(
            sessionId: sessionId,
            messageId: mid,
            source: 'diagnosis',
            teachingDecision: 'train',
            targetSyndromeId: 'P002',
            taskType: 'analyze',
            taskDescription: '分析动作细节',
            difficulty: 'medium',
            evaluationCriteria: const ['c1'],
          ),
        );
        final handler = buildHandler();
        await handler.handleTrainingResult(
          sessionId: sessionId,
          currentSubphase: TeachingSubphase.feedback,
          displayContent: '这次改得还是太急。',
          userContent: '他很生气。',
          trainingSyndromeId: 'P002',
          activeProblems: const [],
          callbacks: cb(),
          trainingResult: TrainingResult.passed,
        );
        final rows = await trainingRepo.queryBySession(sessionId);
        expect(rows, hasLength(1));
        expect(rows.single.suggestionId, sid);
        expect(rows.single.taskType, 'analyze');
      },
    );

    test('#M06 未装配 trainingResultRepo ⇒ 只写 TH，不落 TR（X-041c 语义不变）', () async {
      final handler = buildHandler(withTrainingResultRepo: false);
      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.feedback,
        displayContent: '这次改得还是太急。',
        userContent: '他很生气。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: cb(),
        trainingResult: TrainingResult.passed,
      );
      expect(await trainingRepo.queryBySession(sessionId), isEmpty);
      expect(await studentRepo.getTeachingHistory(sessionId), hasLength(1));
    });

    test(
      '#M07 直接构造 DiagnosisTrainingFeedback：activeProblems 无该症候 ⇒ 不重评估不抛',
      () async {
        final feedback = DiagnosisTrainingFeedback(
          diagnosis: const DiagnosisCapabilityImpl(),
          stateRepo: stateRepo,
          studentModelRepo: studentRepo,
          diagnosisRepo: DiagnosisRepository(db),
          messageInjector: injector(),
          teacherSuggestionRepo: suggestionRepo,
          trainingResultRepo: trainingRepo,
          masteryGate: MasteryGate(trainingRepo),
          onSafeRun: (stage, e, s) => fail('不应走 SafeRun：$stage $e'),
        );
        await feedback.handleTrainingResult(
          sessionId: sessionId,
          currentSubphase: TeachingSubphase.feedback,
          displayContent: '这次改得还是太急。',
          userContent: '他很生气。',
          trainingSyndromeId: 'P001',
          activeProblems: const [],
          callbacks: cb(),
          trainingResult: TrainingResult.passed,
        );
        expect(await trainingRepo.queryBySession(sessionId), hasLength(1));
        expect(await readSubphase(), isNull);
      },
    );
  });

  group('B · DiagnosisCardPersistence', () {
    DiagnosisCardPersistence buildPersistence({
      void Function(String, Object, StackTrace)? onSafeRun,
    }) => DiagnosisCardPersistence(
      sessionRepo: sessionRepo,
      teacherSuggestionRepo: suggestionRepo,
      studentModelRepo: studentRepo,
      onSafeRun: onSafeRun ?? (stage, e, s) => fail('不应走 SafeRun：$stage $e'),
    );

    test('#M08 GenUI 卡片：null/空列表不插；非空插 1 条 genui 消息', () async {
      final p = buildPersistence();
      await p.insertGenuiCardIfAny(sessionId, null);
      await p.insertGenuiCardIfAny(sessionId, const []);
      expect(await sessionRepo.listMessages(sessionId), isEmpty);

      await p.insertGenuiCardIfAny(sessionId, const [
        GenUiComponent(type: 'quiz', data: {'q': '1'}),
      ]);
      final msgs = await sessionRepo.listMessages(sessionId);
      expect(msgs, hasLength(1));
      expect(msgs.single.messageType, 'genui');
      expect(msgs.single.content, contains('"type":"quiz"'));
    });

    test('#M09 风格画像：null 不写；非 null 落库并按字段读回', () async {
      final p = buildPersistence();
      await p.persistStyleProfileIfAny(sessionId, null);
      expect(await studentRepo.getStyleProfile(sessionId), isNull);

      const profile = WritingStyleProfile(
        sensory: SensoryPreference.visual,
        rhythm: RhythmPreference.short,
        narrativeDistance: NarrativeDistance.intimate,
        toneTexture: ToneTexture.spare,
        structure: StructureInstinct.linear,
        summary: '短句白描，动作先行',
      );
      await p.persistStyleProfileIfAny(sessionId, profile);
      final got = await studentRepo.getStyleProfile(sessionId);
      expect(got, isNotNull);
      expect(got!.summary, '短句白描，动作先行');
      expect(got.sensory, SensoryPreference.visual);
      expect(got.rhythm, RhythmPreference.short);
    });

    test('#M10 Teacher 建议：rapidFire 不写；flowBypassed 写建议并插卡；正常写+插卡', () async {
      final p = buildPersistence();
      const result = TeacherResult(
        teachingDecision: 'train',
        teachingReason: 'r',
        naturalLanguage: ' 好 ',
        trainingTask: TrainingTask(
          targetSyndromeId: 'P001',
          taskType: 'rewrite',
          taskDescription: '重写第二段',
          difficulty: 'easy',
          evaluationCriteria: ['c'],
        ),
      );

      // rapidFire ⇒ 建议落库被门控拦下（persistTeacherSuggestion 返回 null）
      final m1 = await sessionRepo.addMessage(sessionId, 'assistant', '诊断结果1');
      await p.persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: result,
        messageId: m1,
        diagnosis: null,
        rapidFire: true,
        flowBypassed: false,
      );
      expect(await suggestionRepo.getActiveSuggestions(sessionId), isEmpty);
      expect(
        (await sessionRepo.listMessages(
          sessionId,
        )).where((m) => m.messageType == 'teacher_suggestion'),
        isEmpty,
      );

      // flowBypassed=true ⇒ 建议落库并插卡（T-20261224-13：升级阀放行建议）
      final m2 = await sessionRepo.addMessage(sessionId, 'assistant', '诊断结果2');
      await p.persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: result,
        messageId: m2,
        diagnosis: null,
        rapidFire: false,
        flowBypassed: true,
      );
      expect(
        await suggestionRepo.getActiveSuggestions(sessionId),
        hasLength(1),
      );
      expect(
        (await sessionRepo.listMessages(
          sessionId,
        )).where((m) => m.messageType == 'teacher_suggestion'),
        hasLength(1),
      );

      // 新会话 + flowBypassed=false ⇒ 建议落库 + 卡片 1 条
      final sid2 = await sessionRepo.createBlankSession();
      final m3 = await sessionRepo.addMessage(sid2, 'assistant', '诊断结果3');
      await p.persistTeacherSuggestionIfAny(
        sessionId: sid2,
        teacherResult: result,
        messageId: m3,
        diagnosis: null,
        rapidFire: false,
        flowBypassed: false,
      );
      expect(await suggestionRepo.getActiveSuggestions(sid2), hasLength(1));
      final cards = (await sessionRepo.listMessages(
        sid2,
      )).where((m) => m.messageType == 'teacher_suggestion').toList();
      expect(cards, hasLength(1));
    });

    // T-20261224-13（B 落地）：升级阀 bypass=true 是「放行建议」，不是「不打断」。
    // 旧条件 `!flowBypassed` 在此用例上必须红（bypass=true 落库但不出卡）。
    test('#M12 flowBypassed=true 仍插建议卡：升级阀放行建议，不反向拦卡', () async {
      final p = buildPersistence();
      const result = TeacherResult(
        teachingDecision: 'train',
        teachingReason: 'r',
        naturalLanguage: '好',
        trainingTask: TrainingTask(
          targetSyndromeId: 'P001',
          taskType: 'rewrite',
          taskDescription: '重写第二段',
          difficulty: 'easy',
          evaluationCriteria: ['c'],
        ),
      );
      final m = await sessionRepo.addMessage(sessionId, 'assistant', '诊断结果');
      await p.persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: result,
        messageId: m,
        diagnosis: null,
        rapidFire: false,
        flowBypassed: true,
      );
      final active = await suggestionRepo.getActiveSuggestions(sessionId);
      expect(active, hasLength(1));
      final cards = (await sessionRepo.listMessages(
        sessionId,
      )).where((m) => m.messageType == 'teacher_suggestion').toList();
      expect(cards, hasLength(1));
      final payload = jsonDecode(cards.single.content) as Map<String, dynamic>;
      expect(payload['suggestionId'], active.single.id);
      expect(payload['targetSyndromeId'], 'P001');
    });

    // T-20261224-13：suggestionId==null 护栏——非 guide/train 档位 DB 层返回
    // null，卡层不得插卡（防「无条件发卡」被误判为通过）。
    test('#M13 非 guide/train 档位不入库也不插卡（suggestionId==null 护栏）', () async {
      final p = buildPersistence();
      const result = TeacherResult(
        teachingDecision: 'encourage',
        teachingReason: 'r',
        naturalLanguage: '继续保持',
      );
      final m = await sessionRepo.addMessage(sessionId, 'assistant', '诊断结果');
      await p.persistTeacherSuggestionIfAny(
        sessionId: sessionId,
        teacherResult: result,
        messageId: m,
        diagnosis: null,
        rapidFire: false,
        flowBypassed: true,
      );
      expect(await suggestionRepo.getActiveSuggestions(sessionId), isEmpty);
      final cards = (await sessionRepo.listMessages(
        sessionId,
      )).where((m) => m.messageType == 'teacher_suggestion').toList();
      expect(cards, isEmpty);
    });

    test('#M11 teacherAdviceText：null/空/空白 ⇒ null；首尾空白 trim', () async {
      final p = buildPersistence();
      expect(p.teacherAdviceText(null), isNull);
      expect(
        p.teacherAdviceText(
          const TeacherResult(
            teachingDecision: 'guide',
            teachingReason: 'r',
            naturalLanguage: '',
          ),
        ),
        isNull,
      );
      expect(
        p.teacherAdviceText(
          const TeacherResult(
            teachingDecision: 'guide',
            teachingReason: 'r',
            naturalLanguage: '   ',
          ),
        ),
        isNull,
      );
      expect(
        p.teacherAdviceText(
          const TeacherResult(
            teachingDecision: 'guide',
            teachingReason: 'r',
            naturalLanguage: ' 好 ',
          ),
        ),
        '好',
      );
    });
  });
}
