// ─────────────────────────────────────────────────────────────
// T-20261224-18 截断静默成功闸 · 行为级红测（只调旧公开 API）
//
// 【为什么另开一个文件，而不是并入 t20261224_18_truncation_gate_test.dart】
//   原测试调用的是本轮**新增**符号（`classifyTruncationFailure` /
//   `recordTransportFailure`），在未修复代码上会直接**编译失败** ——
//   那是「编译级红」，不等于「行为级红」：它没有证明「旧代码会把半截正文
//   当成功」这条行为真的存在，也没证明修复真的改变了行为。
//
//   本文件只走**旧公开入口** `ChatService.sendMessage`（夹具同
//   `chat_service_send_message_test.dart`），不 import 任何本轮新增符号 ⇒
//   在未修复的 HEAD 上能编译、能运行、并跑出红。
//
// 【断言的是行为，不是实现】
//   ① 未见 [DONE] 的 35 字半截正文 ⇒ `error_logs.event=diagnosis_failure`
//      出现一行（旧代码：0 行 ⇒ 红）；
//   ② 会话里出现 `diagnosis_failed` 失败卡（用户可见的失败出口 + 重试载体）
//      （旧代码：0 张 ⇒ 红）；
//   ③ 该条 assistant 回复带「断流」标记（既有 ADR-0011 口径，保持不变）；
//   ④ 反例：同一内容**有 [DONE]** ⇒ 不得出失败留痕、不得插失败卡（闸门不误伤）。
// ─────────────────────────────────────────────────────────────

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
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
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 夹具：半截帧后**对端关流** —— 只推正文帧，不投递 `isDone`（即无 `[DONE]`）。
/// 这是 `truncate_stream` 的真实形态（35 字半截正文 + 无终态帧）。
class _TruncatingLlmClient extends LlmClient {
  _TruncatingLlmClient(this.partial);
  final String partial;
  int callCount = 0;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callCount++;
    for (var i = 0; i < partial.length; i += 10) {
      final end = i + 10 < partial.length ? i + 10 : partial.length;
      callback(
        LlmStreamResponse(content: partial.substring(i, end), isDone: false),
      );
    }
    // 关键：不调用 isDone 帧 —— 模拟「流被对端截断」。
  }
}

/// 反例夹具：同样的正文，但正常收尾（投递 `isDone`）。
class _CompleteLlmClient extends LlmClient {
  _CompleteLlmClient(this.content);
  final String content;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    for (var i = 0; i < content.length; i += 10) {
      final end = i + 10 < content.length ? i + 10 : content.length;
      callback(
        LlmStreamResponse(content: content.substring(i, end), isDone: false),
      );
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    final manuscriptRepo = ManuscriptRepository(db);
    final chapterRepo = ChapterRepository(db);
    final ms = await manuscriptRepo.createManuscript(title: '作品甲');
    final ch = await chapterRepo.createChapter(ms, title: '第一章');
    sessionId = await sessionRepo.getOrCreateSessionForChapter(ms, ch);
    ErrorHandler.instance.resetForTesting();
    ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
  });

  tearDown(() async {
    ErrorHandler.instance.resetForTesting();
    await db.close();
  });

  ChatService buildChatService(LlmClient llmClient) {
    final committer = DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
    );
    final injector = MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      manuscriptRepo: ManuscriptRepository(db),
      diagnosisCommitter: committer,
      material: const MaterialCapabilityImpl(),
    );
    return ChatService(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      referenceRepo: ReferenceRepository(db),
      llmClient: llmClient,
      messageInjector: injector,
      diagnosisFlowHandler: DiagnosisFlowHandler(
        sessionRepo: sessionRepo,
        stateRepo: TeachingStateRepository(db),
        diagnosisRepo: DiagnosisRepository(db),
        studentModelRepo: StudentModelRepository(db),
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
        teacherSuggestionRepo: TeacherSuggestionRepository(db),
        llmClient: llmClient,
        messageInjector: injector,
        diagnosisCommitter: committer,
        diagnosis: const DiagnosisCapabilityImpl(),
        genUi: const GenUiParser(),
      ),
    );
  }

  const defaultOptions = SendMessageOptions(
    phase: TeachingPhase.p0Engage,
    attitude: AttitudeLevel.gentle,
  );

  Future<List<dynamic>> failureLogs() async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final rows = await ErrorLogRepository(
      db,
    ).queryErrorLogs(query: ErrorLogQuery(limit: 100));
    return rows
        .where(
          (r) =>
              r.context != null && r.context!['event'] == 'diagnosis_failure',
        )
        .toList();
  }

  Future<List<Message>> messagesOf(String sid) => sessionRepo.listMessages(sid);

  test('半截正文 + 无 [DONE] ⇒ 必须走失败出口（失败留痕 + 失败卡），不得静默当成功', () async {
    const partial = '本章雨夜场景刚写到一半，医生忽然起身推门'; // 无诊断块、无终态帧
    final service = buildChatService(_TruncatingLlmClient(partial));

    String? completedContent;
    await service.sendMessage(
      sessionId,
      '帮我看看这段',
      SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (content, _) => completedContent = content,
        onError: (_) {},
      ),
      defaultOptions,
    );

    // ① 失败留痕：截断必须落一行 diagnosis_failure（path=send），不许无声无息。
    final logs = await failureLogs();
    expect(
      logs,
      isNotEmpty,
      reason: '未见 [DONE] 的半截正文被当成功收尾 ⇒ 无任何失败留痕（这就是「静默成功」）',
    );
    expect(logs.first.context!['path'], 'send');
    expect(
      logs.first.context!['reason'],
      isNot('empty_stream'),
      reason: '本轮有正文，不属「调用成功但零内容」，不得归 empty_stream',
    );

    // ② 用户可见的失败出口（失败卡 = 重试入口载体）
    final msgs = await messagesOf(sessionId);
    expect(
      msgs.where((m) => m.messageType == 'diagnosis_failed'),
      hasLength(1),
      reason: '截断必须插一张失败卡，否则用户把半截诊断当完整结论',
    );

    // ③ 既有 ADR-0011 口径不变：正文仍落库（不清空已显示的字），但带断流标记
    final assistant = msgs.firstWhere((m) => m.role == 'assistant');
    expect(assistant.truncated, 1, reason: '断流标记是 ADR-0011 既有口径，不得丢');
    expect(assistant.content, contains('医生忽然起身推门'));

    // ④ 已显示的字不被抹掉（不走 onError 清空路径）
    expect(completedContent, contains('医生忽然起身推门'));
  });

  test('反例：同样正文 + 有 [DONE] ⇒ 不得出失败留痕、不得插失败卡（闸门不误伤正常回复）', () async {
    const full = '本章雨夜场景刚写到一半，医生忽然起身推门';
    final service = buildChatService(_CompleteLlmClient(full));

    await service.sendMessage(
      sessionId,
      '帮我看看这段',
      SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (_, _) {},
        onError: (_) {},
      ),
      defaultOptions,
    );

    expect(await failureLogs(), isEmpty, reason: '正常收尾不得留失败痕');
    final msgs = await messagesOf(sessionId);
    expect(msgs.where((m) => m.messageType == 'diagnosis_failed'), isEmpty);
    final assistant = msgs.firstWhere((m) => m.role == 'assistant');
    expect(assistant.truncated, 0);
  });
}
