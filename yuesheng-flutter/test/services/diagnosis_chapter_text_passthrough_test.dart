// ─────────────────────────────────────────────────────────────
// 诊断链「章正文透传」契约测试 —— T-20261214-09 E1
//
// 现状（第十二批 A1 已核）：装配侧 `SendMessageOptions.chapterFullText` 有值，
// 并被 `diagnosis_injection_service` 作为 `materialText` 送进
// `commitDiagnosisAndSuggestions`；但 `DiagnosisInput` 无该字段，
// `_buildDiagnosisInput` 拿到的 `chapterText` 只用于 fingerprint 后被丢弃
// ⇒ `commitDiagnosis`（层 3）拿不到正文。一处断点同时阻塞三张卡：
// `-14-05` 条目级回比 / G-17 evidenceText 注入前置 / `-12-13-14` 引文重锚。
//
// 本组钉三条（层 1 入口 → 层 3 `commitDiagnosis` 收到的入参）：
//   ① 传正文 ⇒ 层 3 非 null 且与入口逐字相等（含换行与全角空格）
//   ② 不传 ⇒ 层 3 为 null（不伪造空串）
//   ③ 传空串 / 纯空白 ⇒ 层 3 原样收到 ''，但 `hasChapterText` 为 false
//      （`''` 不得被当「有正文」放行下游核验）
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals, unnecessary_underscores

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
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

class FakeLlmClient extends LlmClient {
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

/// 在 `commitDiagnosis` 这一层截获入参（层 3 观测点），落库照旧。
class CapturingDiagnosisRepository extends DiagnosisRepository {
  CapturingDiagnosisRepository(AppDatabase db) : super(db);

  final List<DiagnosisInput> received = [];

  @override
  Future<String> commitDiagnosis(DiagnosisInput input) {
    received.add(input);
    return super.commitDiagnosis(input);
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TeachingStateRepository stateRepo;
  late CapturingDiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    stateRepo = TeachingStateRepository(db);
    diagnosisRepo = CapturingDiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
  });

  tearDown(() async => db.close());

  DiagnosisCommitter buildCommitter() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );

  DiagnosisFlowHandler buildHandler() => DiagnosisFlowHandler(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    teacherSuggestionRepo: TeacherSuggestionRepository(db),
    llmClient: FakeLlmClient(),
    messageInjector: MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: studentModelRepo,
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: buildCommitter(),
      material: const MaterialCapabilityImpl(),
    ),
    diagnosisCommitter: buildCommitter(),
    diagnosis: const DiagnosisCapabilityImpl(),
    genUi: const GenUiParser(),
  );

  /// 层 1：以 `materialText`（= 装配侧 `chapterFullText` 的落点）送入诊断链，
  /// 返回层 3 `commitDiagnosis` 实收的入参。
  Future<DiagnosisInput> runChain({required String? materialText}) async {
    diagnosisRepo.received.clear();
    final sid = await sessionRepo.createBlankSession();
    await stateRepo.updatePhase(sid, TeachingPhase.p0Engage.value);
    final msgId = await sessionRepo.addMessage(
      sid,
      'assistant',
      '诊断内容',
      messageType: 'diagnosis_result',
    );
    await buildHandler().commitDiagnosisAndSuggestions(
      sessionId: sid,
      diagnosis: const ParsedDiagnosis(
        syndromes: [],
        suggestedActions: [],
        confidence: 0.8,
      ),
      messageId: msgId,
      primaryRef: null,
      teacherResult: null,
      rapidFire: false,
      flowBypassed: false,
      genuiComponents: null,
      materialText: materialText,
    );
    return diagnosisRepo.received.single;
  }

  test('① 传正文 ⇒ 层 3 非 null 且逐字相等', () async {
    const text = '第一章 风起\n\n　　他推门而入，雨还没停。';
    final input = await runChain(materialText: text);

    expect(input.chapterText, isNotNull, reason: '层 3 必须拿得到正文，不得被丢弃');
    expect(input.chapterText, equals(text), reason: '必须逐字相等（换行/全角空格不归一）');
    expect(input.hasChapterText, isTrue);
    expect(
      input.fingerprint?.chapterHash,
      isNotNull,
      reason: '指纹仍按同一份正文构建（零行为变更）',
    );
  });

  test('② 不传 ⇒ 层 3 为 null（不伪造空串）', () async {
    final input = await runChain(materialText: null);

    expect(input.chapterText, isNull, reason: '缺省必须是 null，不是 ""');
    expect(input.hasChapterText, isFalse);
  });

  test('③ 传空串 / 纯空白 ⇒ 保留原值但与 null 区分，且不算有正文', () async {
    final empty = await runChain(materialText: '');
    expect(empty.chapterText, isNotNull, reason: '空串不得被折叠成 null（两者语义不同）');
    expect(empty.chapterText, isEmpty);
    expect(
      empty.hasChapterText,
      isFalse,
      reason: '"" 不得被当「有正文」放行核验（否则全部引文会被判 not_found）',
    );

    final blank = await runChain(materialText: '   ');
    expect(blank.chapterText, equals('   '), reason: '纯空白原样透传，不做裁剪改写');
    expect(blank.hasChapterText, isFalse);
  });
}
