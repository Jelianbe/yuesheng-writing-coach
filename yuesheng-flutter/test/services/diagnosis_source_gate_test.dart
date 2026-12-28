// ─────────────────────────────────────────────────────────────
// 诊断落库来源闸（T-20261208-07）
//
// 判据：
//   N1 无手稿/章节绑定、无引用、本轮未带材料文本 ⇒ 三表零新增、不插诊断卡；
//   N2 有来源（章节会话）⇒ 诊断照常落库；
//   N3 被拦轮会话里留一行可读说明，不产生诊断卡；
//   N4 连发 3 条无来源消息 ⇒ 摘要卡 0、diagnosis_summary 系统消息 0 条。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals, unnecessary_underscores, no_leading_underscores_for_local_identifiers

import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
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
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

class _FakeLlmClient extends LlmClient {
  final String response;
  int callCount = 0;

  _FakeLlmClient(this.response);

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callCount++;
    for (var i = 0; i < response.length; i += 10) {
      final end = i + 10 < response.length ? i + 10 : response.length;
      callback(
        LlmStreamResponse(content: response.substring(i, end), isDone: false),
      );
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late DiagnosisRepository diagnosisRepo;
  late TeachingStateRepository stateRepo;

  const diagnosisResponse =
      '你的文本节奏偏快。\n[YS_DIAGNOSIS]\n{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2","evidence":[],"explanation":"测试"}],"suggested_actions":[],"confidence":0.8}\n[/YS_DIAGNOSIS]';

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    stateRepo = TeachingStateRepository(db);
  });

  tearDown(() async => db.close());

  ChatService _buildService(String response) {
    final stateRepo = TeachingStateRepository(db);
    final referenceRepo = ReferenceRepository(db);
    final commit = DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: referenceRepo,
      chapterRepo: ChapterRepository(db),
    );
    final injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: referenceRepo,
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: commit,
      material: const MaterialCapabilityImpl(),
    );
    return ChatService(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: diagnosisRepo,
      referenceRepo: referenceRepo,
      llmClient: _FakeLlmClient(response),
      messageInjector: injector,
      diagnosisFlowHandler: DiagnosisFlowHandler(
        sessionRepo: sessionRepo,
        stateRepo: stateRepo,
        diagnosisRepo: diagnosisRepo,
        studentModelRepo: StudentModelRepository(db),
        referenceRepo: referenceRepo,
        chapterRepo: ChapterRepository(db),
        teacherSuggestionRepo: TeacherSuggestionRepository(db),
        llmClient: _FakeLlmClient(response),
        messageInjector: injector,
        diagnosisCommitter: commit,
        diagnosis: const DiagnosisCapabilityImpl(),
        genUi: const GenUiParser(),
      ),
    );
  }

  ChatService buildService() => _buildService(diagnosisResponse);

  Future<void> _send(
    ChatService service,
    String sessionId, {
    String? chapterFullText,
  }) async {
    await service.sendMessage(
      sessionId,
      '帮我看看这一章',
      SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (_, __) {},
        onError: (_) {},
      ),
      SendMessageOptions(
        phase: TeachingPhase.p0Engage,
        attitude: AttitudeLevel.gentle,
        chapterFullText: chapterFullText,
      ),
    );
  }

  test('N1 无来源轮：三表零新增、无诊断卡、原话保留（2026-12-28 口径）', () async {
    final sid = await sessionRepo.createBlankSession();
    final service = buildService();

    await _send(service, sid);

    expect(await diagnosisRepo.listDiagnosisHistory(sid), isEmpty);
    expect(await diagnosisRepo.listActiveProblems(sid), isEmpty);
    // 会话创建即播种 P0_ENGAGE 状态行（bootstrap 既有行为）；闸门拦截不得推进阶段。
    final blockedState = await stateRepo.getTeachingState(sid);
    expect(blockedState, isNotNull);
    expect(blockedState!.currentPhase, 'P0_ENGAGE');
    expect(blockedState.currentSubphase, isNull);
    final messages = await sessionRepo.listMessages(sid);
    expect(
      messages.where((m) => m.messageType == 'diagnosis_summary'),
      isEmpty,
    );
    final assistant = messages.firstWhere((m) => m.role == 'assistant');
    // 2026-12-28 口径：无源拦截不再整句抹掉模型原话；有可见回复则原样保留，
    // 仅不落诊断、不插摘要卡。
    expect(assistant.content, contains('你的文本节奏偏快'));
    expect(assistant.content, isNot(contains('本轮没有可用原文')));
  });

  // ── AC-5 直测来源闸（T-20261218-06）：核验五源皆空时 hasDiagnosisSource ──

  test('AC-5 直测：无 primaryRef/无正文/无全文/未绑定/无引用 ⇒ 闸返回 false', () async {
    final sid = await sessionRepo.createBlankSession();
    final commit = DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
    );
    final injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: commit,
      material: const MaterialCapabilityImpl(),
    );
    final handler = DiagnosisFlowHandler(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      teacherSuggestionRepo: TeacherSuggestionRepository(db),
      llmClient: _FakeLlmClient(diagnosisResponse),
      messageInjector: injector,
      diagnosisCommitter: commit,
      diagnosis: const DiagnosisCapabilityImpl(),
      genUi: const GenUiParser(),
    );

    final allowed = await handler.hasDiagnosisSource(
      sessionId: sid,
      primaryRef: null,
      chapterContent: null,
      options: const SendMessageOptions(
        phase: TeachingPhase.p0Engage,
        attitude: AttitudeLevel.gentle,
      ),
    );
    expect(allowed, isFalse, reason: '五源皆空必须被拦');
  });

  test('N2 章节会话：本轮带章正文 ⇒ 放行，诊断照常落库', () async {
    final manuscriptRepo = ManuscriptRepository(db);
    final chapterRepo = ChapterRepository(db);
    final ms = await manuscriptRepo.createManuscript(title: '作品甲');
    final ch = await chapterRepo.createChapter(ms, title: '第一章');
    final sid = await sessionRepo.getOrCreateSessionForChapter(ms, ch);
    final service = buildService();

    // 2026-12-28 口径修正：光「绑了书/章」不再算来源，本轮必须真有正文。
    await _send(service, sid, chapterFullText: '第一章正文，陵生秋走进承天中学的测验处。' * 20);

    expect(await diagnosisRepo.listDiagnosisHistory(sid), isNotEmpty);
    expect(await diagnosisRepo.listActiveProblems(sid), isNotEmpty);
    expect(await stateRepo.getTeachingState(sid), isNotNull);
  });

  test('N2-b 章节会话但本轮没带正文：不落诊断、原话保留（2026-12-28 回归）', () async {
    final manuscriptRepo = ManuscriptRepository(db);
    final chapterRepo = ChapterRepository(db);
    final ms = await manuscriptRepo.createManuscript(title: '作品乙');
    final ch = await chapterRepo.createChapter(ms, title: '第一章');
    final sid = await sessionRepo.getOrCreateSessionForChapter(ms, ch);
    final service = buildService();

    // 真机现场：书级/章级会话发一句话，本轮 chapterContent 为 null，
    // 原闸以 pass=binding 放行 ⇒ 落一条 chapterChars=0 的诊断 + 「未发现显著问题」。
    await _send(service, sid);

    expect(await diagnosisRepo.listDiagnosisHistory(sid), isEmpty);
    final messages = await sessionRepo.listMessages(sid);
    expect(
      messages.where((m) => m.messageType == 'diagnosis_summary'),
      isEmpty,
    );
    // 无源拦截保留原话：可见回复不被替换成无源说明。
    expect(
      messages.map((m) => m.content).any((c) => c.contains('本轮没有可用原文')),
      isFalse,
    );
    final assistant = messages.firstWhere((m) => m.role == 'assistant');
    expect(assistant.content, contains('你的文本节奏偏快'));
  });

  test('N2-c 无源且本轮可见回复为空：才落无源说明占位（2026-12-28 回归）', () async {
    final sid = await sessionRepo.createBlankSession();
    // 纯协议块、剥块后可见文本为空 ⇒ 气泡不能留白，落一句无源说明。
    const emptyVisible =
        '[YS_DIAGNOSIS]\n{"syndromes":[],"suggested_actions":[],"confidence":0.3}\n[/YS_DIAGNOSIS]';
    final service = _buildService(emptyVisible);

    await _send(service, sid);

    expect(await diagnosisRepo.listDiagnosisHistory(sid), isEmpty);
    final messages = await sessionRepo.listMessages(sid);
    expect(
      messages.where((m) => m.messageType == 'diagnosis_summary'),
      isEmpty,
    );
    final assistant = messages.firstWhere((m) => m.role == 'assistant');
    expect(assistant.content, '这一轮没读到可诊断的正文（未取到章节正文），未开始诊断。');
  });

  test('N4 连发 3 条无来源消息：摘要卡 0、diagnosis_summary 0 条', () async {
    final sid = await sessionRepo.createBlankSession();
    final service = buildService();

    for (var i = 0; i < 3; i++) {
      await _send(service, sid);
    }

    final messages = await sessionRepo.listMessages(sid);
    expect(
      messages.where((m) => m.messageType == 'diagnosis_summary'),
      isEmpty,
    );
    expect(await diagnosisRepo.listDiagnosisHistory(sid), isEmpty);
  });

  // ── AC-6（T-20261218-07）：来源闸留痕静态断言；OR 语义与放行结果不变 ──

  test('AC-6 三源分支 + block=none 痕迹串存在于源码', () {
    final src = File(
      'lib/services/diagnosis_flow_handler.dart',
    ).readAsStringSync();
    expect(src, contains('[SourceGate] pass=binding'));
    expect(src, contains('[SourceGate] pass=reference'));
    expect(src, contains('[SourceGate] pass=material'));
    expect(src, contains('[SourceGate] block=none'));
  });
}
