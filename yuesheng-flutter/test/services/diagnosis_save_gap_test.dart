// ─────────────────────────────────────────────────────────────
// DiagnosisSaveGap 服务层测试 — T-20261207-07（E 类静默缺口收口 · pr9）
//
// 覆盖：
//   AC1/AC2 注入摘要卡插入失败（diagnosis_summary 写入抛异常）→ 内存态缺口表
//           登记对应 assistant 消息；零症候（syndromes 为空）同样登记。
//   AC5     缺口是内存态：messages 表不新增缺口提示行；失败路径只登记内存表。
//   AC3     成功路径不登记缺口（提示不说谎）。
//
// 屏幕断言（正文气泡下方出现 / 成功路径 findsNothing / 正文逐字不变）见
// `test/widgets/message_list_test.dart`。本文件钉服务侧的登记与不落库语义。
// ─────────────────────────────────────────────────────────────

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
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/diagnosis_save_gap.dart';
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 注入摘要卡插入失败：仅 `diagnosis_summary` 写入抛异常，其余消息照常落库
/// （对齐真机「诊断历史写入成功、唯独摘要卡插不进」的失败切面）。
class _SummaryThrowingSessionRepo extends SessionRepository {
  _SummaryThrowingSessionRepo(AppDatabase db) : super(db);

  @override
  Future<String> addMessage(
    String sessionId,
    String role,
    String content, {
    String messageType = 'chat',
    String? referencesJson,
  }) async {
    if (messageType == 'diagnosis_summary') {
      throw Exception('injected: diagnosis_summary insert failure');
    }
    return super.addMessage(
      sessionId,
      role,
      content,
      messageType: messageType,
      referencesJson: referencesJson,
    );
  }
}

class _FixedLlmClient extends LlmClient {
  _FixedLlmClient(this._response);

  final String _response;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    if (_response.isNotEmpty) {
      callback(LlmStreamResponse(content: _response, isDone: false));
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

ChatService _buildService(
  AppDatabase db,
  LlmClient llm,
  SessionRepository sessionRepo,
) {
  DiagnosisCommitter committer() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
  );
  MessageInjector injector() => MessageInjector(
    sessionRepo: sessionRepo,
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    manuscriptRepo: ManuscriptRepository(db),
    diagnosisCommitter: committer(),
    material: const MaterialCapabilityImpl(),
  );
  return ChatService(
    sessionRepo: sessionRepo,
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    referenceRepo: ReferenceRepository(db),
    llmClient: llm,
    messageInjector: injector(),
    diagnosisFlowHandler: DiagnosisFlowHandler(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      teacherSuggestionRepo: TeacherSuggestionRepository(db),
      llmClient: llm,
      messageInjector: injector(),
      diagnosisCommitter: committer(),
      diagnosis: const DiagnosisCapabilityImpl(),
      genUi: const GenUiParser(),
    ),
  );
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late ManuscriptRepository manuscriptRepo;
  late ChapterRepository chapterRepo;
  late String sessionId;

  setUp(() async {
    diagnosisSaveGapStore.clear();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    manuscriptRepo = ManuscriptRepository(db);
    chapterRepo = ChapterRepository(db);
    // T-20261208-07：诊断提交断言，会话须挂章节来源（落库来源闸放行）。
    final ms = await manuscriptRepo.createManuscript(title: '作品甲');
    final ch = await chapterRepo.createChapter(ms, title: '第一章');
    sessionId = await sessionRepo.getOrCreateSessionForChapter(ms, ch);
  });

  tearDown(() async {
    diagnosisSaveGapStore.clear();
    await db.close();
  });

  SendMessageCallbacks noOpCallbacks() => SendMessageCallbacks(
    onStream: (_) {},
    onComplete: (_, _) {},
    onError: (_) {},
  );

  test('AC1/AC5 摘要卡插入失败 → 内存态登记缺口，messages 表无新增摘要行', () async {
    final throwing = _SummaryThrowingSessionRepo(db);
    const oneSyndromeBlock =
        '[YS_DIAGNOSIS]{"syndromes":[{"syndrome_id":"P001","name":"情绪直白",'
        '"severity":"L2","evidence":["第3段"],"explanation":"情绪描写过于直白"}],'
        '"suggested_actions":[],"confidence":0.8}[/YS_DIAGNOSIS]';
    final svc = _buildService(
      db,
      _FixedLlmClient('这段开头张力立住了。$oneSyndromeBlock'),
      throwing,
    );

    await svc.sendMessage(
      sessionId,
      '帮我看看这段',
      noOpCallbacks(),
      const SendMessageOptions(
        phase: TeachingPhase.p1World,
        attitude: AttitudeLevel.gentle,
        chapterFullText: '这段开头张力立住了，他攥紧袖口没有说话。',
      ),
    );

    final rows = await throwing.listMessages(sessionId);
    expect(
      rows.where((m) => m.messageType == 'diagnosis_summary'),
      isEmpty,
      reason: '摘要卡插入失败 ⇒ messages 表不得出现 diagnosis_summary 行',
    );
    final assistantId = rows.firstWhere((m) => m.role == 'assistant').id;
    expect(
      diagnosisSaveGapStore.ids,
      {assistantId},
      reason: '登记 id 必须正是本轮 assistant 消息 id（接线钉死，不接受非空即过）',
    );
  });

  test('AC2 零症候（syndromes 为空）+ 摘要卡失败 → 同一缺口登记', () async {
    final throwing = _SummaryThrowingSessionRepo(db);
    const emptySyndromeBlock =
        '[YS_DIAGNOSIS]{"syndromes":[],"suggested_actions":[],"confidence":0.8}[/YS_DIAGNOSIS]';
    final svc = _buildService(
      db,
      _FixedLlmClient('本次没看到明显问题。$emptySyndromeBlock'),
      throwing,
    );

    await svc.sendMessage(
      sessionId,
      '这轮有毛病吗',
      noOpCallbacks(),
      const SendMessageOptions(
        phase: TeachingPhase.p1World,
        attitude: AttitudeLevel.gentle,
        chapterFullText: '巷口的雾散了一半，他低头把衣领又收紧了些。',
      ),
    );

    final rows = await throwing.listMessages(sessionId);
    final assistantId = rows.firstWhere((m) => m.role == 'assistant').id;
    expect(
      diagnosisSaveGapStore.ids,
      {assistantId},
      reason: '零症候 + 摘要卡失败：登记 id 必须正是本轮 assistant 消息 id',
    );
  });

  test('AC3 成功路径 → 不登记缺口，提示不说谎', () async {
    final svc = _buildService(
      db,
      _FixedLlmClient('这段的开头张力立住了，继续保持。'),
      sessionRepo,
    );

    await svc.sendMessage(
      sessionId,
      '你好',
      noOpCallbacks(),
      const SendMessageOptions(
        phase: TeachingPhase.p1World,
        attitude: AttitudeLevel.gentle,
      ),
    );

    expect(diagnosisSaveGapStore.ids, isEmpty);
  });
}
