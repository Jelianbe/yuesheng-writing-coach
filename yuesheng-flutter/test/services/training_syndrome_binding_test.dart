import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late DiagnosisRepository diagnosisRepo;
  late MessageInjector injector;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: DiagnosisCommitter(
        sessionRepo: sessionRepo,
        stateRepo: TeachingStateRepository(db),
        diagnosisRepo: diagnosisRepo,
        studentModelRepo: StudentModelRepository(db),
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
      ),
      material: const MaterialCapabilityImpl(),
    );
    sessionId = await sessionRepo.createBlankSession();
    final messageId = await sessionRepo.addMessage(
      sessionId,
      'assistant',
      '诊断',
    );
    await diagnosisRepo.commitDiagnosis(
      DiagnosisInput(
        sessionId: sessionId,
        messageId: messageId,
        syndromes: const [
          {
            'syndrome_id': 'P001',
            'name': '情绪标签化',
            'severity': 'L2',
            'evidence': ['她很难过。', '她难过地低下头。'],
            'explanation': '情绪被直接盖章',
          },
          {
            'syndrome_id': 'P003',
            'name': '视角漂移',
            'severity': 'L2',
            'evidence': ['他忽然想知道她在想什么。', '他想着她的心事。'],
            'explanation': '叙述视角发生切换',
          },
        ],
        suggestedActions: const ['分别练习'],
        confidence: 0.9,
        currentTeachingFocusId: 'P001',
      ),
    );
  });

  tearDown(() async => db.close());

  test('显式 P003 优先于 AI focus P001，并返回 P003 供训练记账', () async {
    expect(await diagnosisRepo.getLatestTeachingFocus(sessionId), 'P001');

    final result = await injector.injectDiagnosisLock(
      sessionId: sessionId,
      content: '提交训练作答',
      activeProblems: await diagnosisRepo.listActiveProblems(sessionId),
      currentSubphase: TeachingSubphase.feedback,
      beginnerLevel: null,
      messages: [],
      markStage: (_) {},
      trainingSyndromeId: 'P003',
    );

    expect(result, 'P003');
  });

  test('空字符串显式 ID 与未提供 ID 保持相同 focus 且不产生空 ID 拒绝', () async {
    final activeProblems = await diagnosisRepo.listActiveProblems(sessionId);
    expect(
      activeProblems.map((p) => p.syndromeId),
      unorderedEquals(['P001', 'P003']),
    );

    Future<({String? id, List<String> messages})> inject(String? id) async {
      final messages = <ChatMessage>[];
      final result = await injector.injectDiagnosisLock(
        sessionId: sessionId,
        content: '提交训练作答',
        activeProblems: activeProblems,
        currentSubphase: TeachingSubphase.feedback,
        beginnerLevel: null,
        messages: messages,
        markStage: (_) {},
        trainingSyndromeId: id,
      );
      return (
        id: result,
        messages: messages.map((m) => '${m.role}: ${m.content}').toList(),
      );
    }

    final omitted = await inject(null);
    final empty = await inject('');

    expect(omitted.id, 'P001');
    expect(empty.id, omitted.id);
    expect(empty.messages, omitted.messages);
    expect(empty.messages.join('\n'), isNot(contains('用户切换  不在池中')));
  });

  test('显式 ID 不在活跃集时仍返回该 ID，且不注入伪造活跃上下文', () async {
    final messages = <ChatMessage>[];

    final result = await injector.injectDiagnosisLock(
      sessionId: sessionId,
      content: '提交训练作答',
      activeProblems: const [],
      currentSubphase: TeachingSubphase.feedback,
      beginnerLevel: null,
      messages: messages,
      markStage: (_) {},
      trainingSyndromeId: 'P003',
    );

    expect(result, 'P003');
    expect(messages, isEmpty);
  });
}
