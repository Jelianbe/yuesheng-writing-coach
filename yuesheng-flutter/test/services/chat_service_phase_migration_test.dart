// ─────────────────────────────────────────────────────────────
// chat_service 阶段迁移校验测试 — 批次5 M4-B / M4-C
//
// 覆盖：
//   M4-B: validatePhaseTransition 在 AI 驱动迁移路径的拦截
//     #1 非法跳级 P2→P4 被拦截
//     #2 合法递进 P2→P3 被放行
//   M4-C: phasePassRate 在自动迁移路径（M4-A）的达标率校验
//     #3 达标率 ≥ 0.7 → 自动迁移放行
//     #4 达标率 < 0.7 → 自动迁移拦截
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals, unnecessary_underscores

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/pilot_metrics_repository.dart'
    show PilotEventTypes, PilotMetricsRepository;
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_service.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/types/teaching_types.dart';

import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks, SendMessageOptions;
import 'package:writingcoach/services/p0_verify/anchor.dart';
import 'package:writingcoach/services/p0_verify/anchor_probe.dart';

class FakeLlmClient extends LlmClient {
  final String _fullResponse;
  final int _chunkSize;

  /// 第二次及后续调用（如 Teacher 触发）返回的响应；null 则复用 [_fullResponse]
  final String? _subsequentResponse;

  /// 记录每次 streamChat 收到的 messages（批次6 M2 断言用）
  final List<List<ChatMessage>> calls = [];

  FakeLlmClient(
    this._fullResponse, {
    int chunkSize = 10,
    String? subsequentResponse,
  }) : _chunkSize = chunkSize,
       _subsequentResponse = subsequentResponse;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    calls.add(messages);
    final body = calls.length == 1
        ? _fullResponse
        : (_subsequentResponse ?? _fullResponse);
    for (int i = 0; i < body.length; i += _chunkSize) {
      final end = i + _chunkSize < body.length ? _chunkSize : body.length - i;
      callback(
        LlmStreamResponse(content: body.substring(i, i + end), isDone: false),
      );
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TeachingStateRepository stateRepo;
  late DiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;
  late ManuscriptRepository manuscriptRepo;
  late ChapterRepository chapterRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    stateRepo = TeachingStateRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
    manuscriptRepo = ManuscriptRepository(db);
    chapterRepo = ChapterRepository(db);
    // T-20261208-07：诊断提交/阶段迁移断言，会话须挂章节来源（落库来源闸放行）。
    final ms = await manuscriptRepo.createManuscript(title: '作品甲');
    final ch = await chapterRepo.createChapter(ms, title: '第一章');
    sessionId = await sessionRepo.getOrCreateSessionForChapter(ms, ch);
  });

  tearDown(() async => db.close());

  /// 构造 ChatService
  ///
  /// ADR-C74 K-2：阶段迁移已迁至 DiagnosisCommitter.applyPhaseMigration，
  /// 构造时必须装 DiagnosisCommitter 否则 sendMessage 链路退化为不调迁移。
  ChatService buildChatService(
    LlmClient llmClient, {

    /// 仅为 P0-a 落库测试注入；默认 null ⇒ 既有用例行为一字不变
    /// （可选依赖语义：不装配就跳过落库）。
    PilotMetricsRepository? pilotMetricsRepo,
  }) {
    return ChatService(
      sessionRepo: sessionRepo,
      stateRepo: stateRepo,
      diagnosisRepo: diagnosisRepo,
      referenceRepo: ReferenceRepository(db),
      llmClient: llmClient,

      messageInjector: MessageInjector(
        sessionRepo: sessionRepo,

        diagnosisRepo: DiagnosisRepository(db),

        studentModelRepo: StudentModelRepository(db),

        referenceRepo: ReferenceRepository(db),

        chapterRepo: ChapterRepository(db),

        manuscriptRepo: ManuscriptRepository(db),

        diagnosisCommitter: DiagnosisCommitter(
          sessionRepo: sessionRepo,

          stateRepo: stateRepo,

          diagnosisRepo: diagnosisRepo,

          studentModelRepo: studentModelRepo,

          // ADR-C74 K-4：实体/事实落库辅助需要 referenceRepo + chapterRepo
          referenceRepo: ReferenceRepository(db),

          chapterRepo: ChapterRepository(db),
        ),

        material: const MaterialCapabilityImpl(),
      ),

      diagnosisFlowHandler: DiagnosisFlowHandler(
        sessionRepo: sessionRepo,
        stateRepo: stateRepo,
        diagnosisRepo: diagnosisRepo,
        studentModelRepo: studentModelRepo,
        referenceRepo: ReferenceRepository(db),
        chapterRepo: ChapterRepository(db),
        teacherSuggestionRepo: TeacherSuggestionRepository(db),
        llmClient: llmClient,

        messageInjector: MessageInjector(
          sessionRepo: sessionRepo,

          diagnosisRepo: DiagnosisRepository(db),

          studentModelRepo: StudentModelRepository(db),

          referenceRepo: ReferenceRepository(db),

          chapterRepo: ChapterRepository(db),

          manuscriptRepo: ManuscriptRepository(db),

          diagnosisCommitter: DiagnosisCommitter(
            sessionRepo: sessionRepo,

            stateRepo: stateRepo,

            diagnosisRepo: diagnosisRepo,

            studentModelRepo: studentModelRepo,

            // ADR-C74 K-4：实体/事实落库辅助需要 referenceRepo + chapterRepo
            referenceRepo: ReferenceRepository(db),

            chapterRepo: ChapterRepository(db),
          ),

          material: const MaterialCapabilityImpl(),
        ),
        diagnosisCommitter: DiagnosisCommitter(
          sessionRepo: sessionRepo,
          stateRepo: stateRepo,
          diagnosisRepo: diagnosisRepo,
          studentModelRepo: studentModelRepo,
          // ADR-C74 K-4：实体/事实落库辅助需要 referenceRepo + chapterRepo
          referenceRepo: ReferenceRepository(db),
          chapterRepo: ChapterRepository(db),
        ),
        diagnosis: const DiagnosisCapabilityImpl(),
        genUi: const GenUiParser(),
        pilotMetricsRepo: pilotMetricsRepo,
      ),
    );
  }

  /// 设置教学状态：phase + beginnerLevel
  Future<void> setTeachingState({
    required TeachingPhase phase,
    required BeginnerLevel level,
  }) async {
    await stateRepo.updatePhase(sessionId, phase.value);
    await stateRepo.updateBeginnerLevel(sessionId, level.value);
  }

  /// 构造诊断 LLM 响应（含 suggestedPhase 可选）
  String buildDiagnosisResponse({
    String? suggestedPhase,
    String syndromeId = 's1',
    String severity = 'L2',
  }) {
    final phaseField = suggestedPhase != null
        ? ',"suggested_phase":"$suggestedPhase"'
        : '';
    return '诊断完成。'
        '\n[YS_DIAGNOSIS]'
        '\n{"syndromes":[{"syndrome_id":"$syndromeId","name":"叙事含糊","severity":"$severity","evidence":[],"explanation":"测试"}],"suggested_actions":[],"confidence":0.8$phaseField}'
        '\n[/YS_DIAGNOSIS]';
  }

  /// 种子一条诊断 + 活跃症候，然后手动 resolve
  Future<void> seedAndResolveProblem({String syndromeId = 's1'}) async {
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
        syndromes: [
          {'syndrome_id': syndromeId, 'name': '叙事含糊', 'severity': 'L2'},
        ],
        suggestedActions: const [],
        confidence: 0.8,
      ),
    );
    // 手动 resolve（模拟学员标记完成或 FSM mastered 路径）
    await diagnosisRepo.resolveProblem(sessionId, syndromeId);
  }

  /// 追加 confirmation 历史记录
  Future<void> addConfirmation({
    required String action,
    String syndromeId = 's1',
  }) async {
    await studentModelRepo.appendTeachingHistory(sessionId, {
      'type': 'confirmation',
      'syndromes': [syndromeId],
      'action': action,
      'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'sessionId': sessionId,
    });
  }

  const p2Options = SendMessageOptions(
    phase: TeachingPhase.p2PracticeLoop,
    attitude: AttitudeLevel.gentle,
    chapterFullText: '他把这段文字又读了一遍，指尖在桌沿轻轻敲着，眉头没有松开。',
  );

  // ── M4-B：AI 驱动迁移路径合法性校验 ──

  group('M4-B validatePhaseTransition', () {
    test('#1 非法跳级 P2→P4 被拦截，phase 保持 P2', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P4_REVIEW')),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: 'P2→P4 跳级非法，应被 validatePhaseTransition 拦截',
      );
    });

    test('#2 合法递进 P2→P3 被放行，phase 变为 P3', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING')),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: 'P2→P3 相邻递进合法，应被放行',
      );
    });

    test('#3 非法回退 P2→P0 被拦截，phase 保持 P2', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P0_ENGAGE')),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: 'P2→P0 回退非法，应被拦截',
      );
    });
  });

  // ── C54 方案 C：首诊双信号确定性降级（ADR-C54 §7.3）──
  //
  // 背景：首诊（首次展示文本 + 首次诊断出症候）时 P0→P1 与 P1→P2 信号
  // 同时成立，suggested_phase 单值只能填一个——4 个模型实例实测证明
  // 采样决定教学路径。方案 C 让代码确定性降级，无论 AI 填哪个，
  // P0 首诊落库恒为 P1_WORLD。

  group('C54 方案 C：首诊双信号', () {
    test('#C1 P0 + N3 + suggested_phase=P2 → 降级落库 P1（C-2 clamp）', () async {
      await setTeachingState(
        phase: TeachingPhase.p0Engage,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(
          buildDiagnosisResponse(suggestedPhase: 'P2_PRACTICE_LOOP'),
        ),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他盯着纸面半天没落下笔，窗外的天色一点点暗下来。',
        ),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p1World.value,
        reason: 'C-2：P0→P2 跨一格应确定性降级为 P0→P1，而非整轮丢弃',
      );
    });

    test('#C2 P0 + N3 + suggested_phase=P1 → 透传落库 P1（C-3 收窄）', () async {
      await setTeachingState(
        phase: TeachingPhase.p0Engage,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P1_WORLD')),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '雨丝斜斜打在窗上，他把话咽回去，只盯着那段文字。',
        ),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p1World.value,
        reason:
            'C-3：current 未越过 P1 时 N3+P1 不提升——'
            '修复前会被规则 3 改写成 P2 再被拦截，P0 学员整轮不动',
      );
    });

    test('#C3 P0 + N0 + 任意 suggested_phase → 保持 P0（规则1 挂起，既有设计）', () async {
      await setTeachingState(
        phase: TeachingPhase.p0Engage,
        level: BeginnerLevel.n0Engage,
      );

      final chatService = buildChatService(
        FakeLlmClient(
          buildDiagnosisResponse(suggestedPhase: 'P2_PRACTICE_LOOP'),
        ),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
        ),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p0Engage.value,
        reason: '规则1（N0-N2 P 系虚拟挂起）是刻意设计，C54 不得误改',
      );
    });

    test('#C4 回归守卫：P2 + N3 + P4 → 保持 P2（收窄条件不得放宽到 P2+）', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P4_REVIEW')),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason:
            'clampEarlyPhaseSkip 仅覆盖 P0/P1；P2→P4 跨级维持拦截'
            '（与 #1 双重锁定）',
      );
    });
  });

  // ── M4-C：自动迁移达标率校验 ──

  group('M4-C phasePassRate', () {
    test('#4 达标率 ≥ 0.7 → 自动迁移 P2→P3 放行', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );
      // 种子症候并 resolve（让 remaining.isEmpty）
      await seedAndResolveProblem();
      // 3 条 confirmed（≥ minPhaseMigrationSamples=3）→ passRate = 1.0 ≥ 0.7
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse()),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: '达标率 1.0 ≥ 0.7，所有症候已 resolved，应自动迁移到 P3',
      );
    });

    test('#5 达标率 < 0.7 → 自动迁移拦截，phase 保持 P2', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );
      await seedAndResolveProblem();
      // 1 confirmed + 2 disputed → passRate ≈ 0.33 < 0.7
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'disputed');
      await addConfirmation(action: 'disputed');

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse()),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: '达标率 0.33 < 0.7，即使所有症候已 resolved 也不应迁移',
      );
    });

    test('#6 无 confirmation 记录 → 中性值 0.5 < 0.7，迁移拦截', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );
      await seedAndResolveProblem();
      // 无 confirmation 记录 → passRate = 0.5

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse()),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: '无训练确认记录 passRate=0.5 < 0.7，不应迁移',
      );
    });
  });

  // ── 批次1 C5/H3：阶段迁移双路径互斥 ──
  //
  // 修复前：路径1（AI 驱动）迁移后路径2（M4-A 自动）无条件继续，
  // 同轮可链式双跳（P1→P2→P3）。修复后：路径1 成功迁移即 return。

  group('C5/H3 双路径互斥（批次1）', () {
    test('#A1 路径1 AI 迁移命中后路径2 不执行（P1→P2，不链式双跳到 P3）', () async {
      await setTeachingState(
        phase: TeachingPhase.p1World,
        level: BeginnerLevel.n3Diagnose,
      );
      // remaining.isEmpty + passRate 1.0（3 条确认 ≥ 最小样本）→ 路径2 具备放行条件
      await seedAndResolveProblem();
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');

      final chatService = buildChatService(
        FakeLlmClient(
          buildDiagnosisResponse(suggestedPhase: 'P2_PRACTICE_LOOP'),
        ),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他把那段话读了两遍，指节在桌沿慢慢收紧，没有立刻动笔。',
        ),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: '路径1 已迁移 P1→P2，路径2 不应再链式双跳（P2→P3）',
      );
    });

    test('#A2 路径1 未产生迁移（suggested=当前阶段）→ 路径2 仍可评估推进', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );
      await seedAndResolveProblem();
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');

      final chatService = buildChatService(
        FakeLlmClient(
          buildDiagnosisResponse(suggestedPhase: 'P2_PRACTICE_LOOP'),
        ),
      );

      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        p2Options,
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: '路径1 同阶段不迁移（suggested=P2, current=P2），路径2 应正常推进 P2→P3',
      );
    });
  });

  // ── 批次6 D1：commitDiagnosisFromContent 复用阶段迁移 ──

  group('D1 commitDiagnosisFromContent 阶段推进（批次6）', () {
    test('#7 分块诊断路径：AI suggestedPhase 合法 → 阶段推进', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING')),
      );

      // 直接调用 commitDiagnosisFromContent（模拟超长章节分块诊断完成后的落库）
      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING'),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: 'D1: 分块诊断路径也应触发 resolver 阶段推进（P2→P3）',
      );
    });

    test('#8 分块诊断路径：非法跳级 suggestedPhase → 阶段保持', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P4_REVIEW')),
      );

      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: buildDiagnosisResponse(suggestedPhase: 'P4_REVIEW'),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: 'D1: 分块诊断路径同样受 M4-B 校验拦截（P2→P4 跳级）',
      );
    });

    test('#9 分块诊断路径：所有症候 resolved + 达标率达标 → 自动迁移', () async {
      await setTeachingState(
        phase: TeachingPhase.p2PracticeLoop,
        level: BeginnerLevel.n3Diagnose,
      );
      await seedAndResolveProblem();
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');
      await addConfirmation(action: 'confirmed');

      final chatService = buildChatService(
        FakeLlmClient(buildDiagnosisResponse()),
      );

      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: buildDiagnosisResponse(),
      );

      final ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: 'D1: 分块诊断路径也应触发 M4-A 自动迁移（达标率 1.0 ≥ 0.7）',
      );
    });
  });

  // ── 批次6 M2：sendMessage 阶段上下文取 DB currentPhase ──

  group('M2 阶段上下文以 DB 为准（批次6）', () {
    test('#10 DB phase=P3 + N4 → system prompt 用进阶阶段（非硬编码 P0）', () async {
      await setTeachingState(
        phase: TeachingPhase.p3Training,
        level: BeginnerLevel.n4Independent,
      );

      final fake = FakeLlmClient(buildDiagnosisResponse());
      final chatService = buildChatService(fake);

      // options.phase 硬编码 P0（模拟 chat_page 现状），DB 为 P3
      await chatService.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
        ),
      );

      // system message 应含 advanced-phases skill（P3/P4 专属，标志文本）
      final systemPrompt = fake.calls.first
          .where((m) => m.role == 'system')
          .map((m) => m.content)
          .join('\n');
      expect(
        systemPrompt,
        contains('进阶阶段指引'),
        reason: 'M2: system prompt 阶段上下文应取 DB currentPhase=P3，而非硬编码 P0',
      );
    });

    test('#11 DB 无 teaching_state → 回退 options.phase（P0，不加载 L2 进阶）', () async {
      // 不设置 teaching state（保持空）
      final fake = FakeLlmClient(buildDiagnosisResponse());
      final chatService = buildChatService(fake);

      await chatService.sendMessage(
        sessionId,
        '你好',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
        ),
      );

      final systemPrompt = fake.calls.first
          .where((m) => m.role == 'system')
          .map((m) => m.content)
          .join('\n');
      expect(
        systemPrompt,
        isNot(contains('进阶阶段指引')),
        reason: 'M2: 无 DB 状态时回退 options.phase=P0，不应加载进阶阶段',
      );
    });
  });

  // ── O2：outline 沉淀解除装配依赖（批次7）──
  //
  // 改造前：OutlineService 在 ChatService 构造时 eager 构建，
  //        装配依赖作为「静默条件」——装配了 repo 但服务却可能不可用。
  // 改造后：保留 outlineRepo 引用，服务首次使用时懒加载（_ensureOutlineService），
  //        只要装配了 repo，大纲注入 + 提取落库必然可用。
  // 本组验证懒加载路径端到端可用（未使用真实 API，FakeLlmClient 返回协议块）。

  group('O2 outline 懒加载（批次7）', () {
    test('#12 装配 outlineRepo → 懒加载服务仍能完成大纲提取落库', () async {
      final outlineRepo = OutlineRepository(db);
      final chapterRepo = ChapterRepository(db);
      final msRepo = ManuscriptRepository(db);
      final refRepo = ReferenceRepository(db);

      final manuscriptId = await msRepo.createManuscript(title: 'O2 测试手稿');
      final chapterId = await chapterRepo.createChapter(
        manuscriptId,
        title: '第一章',
        content: '正文内容',
      );
      await refRepo.addReference(
        sessionId,
        'chapter',
        chapterId,
        isPrimary: true,
      );

      // 响应同时携带 [YS_DIAGNOSIS] 与 [YS_ENTITY] 块（对齐真实 AI 输出）
      final response =
          '诊断完成。'
          '\n[YS_DIAGNOSIS]'
          '\n{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2","evidence":[],"explanation":"测试"}],"suggested_actions":[],"confidence":0.8}'
          '\n[/YS_DIAGNOSIS]'
          '\n[YS_ENTITY]'
          '\n{"entities":[{"type":"character","key":"王建国","aliases":[],"impressions":[{"text":"巷口守夜人"}]}]}'
          '\n[/YS_ENTITY]';

      final fake = FakeLlmClient(
        response,
        subsequentResponse: '建议：先练一段聚焦动作的短句。',
      );
      final service = ChatService(
        sessionRepo: sessionRepo,
        stateRepo: stateRepo,
        diagnosisRepo: diagnosisRepo,
        referenceRepo: refRepo,
        llmClient: fake,

        messageInjector: MessageInjector(
          sessionRepo: sessionRepo,

          diagnosisRepo: DiagnosisRepository(db),

          studentModelRepo: StudentModelRepository(db),

          referenceRepo: ReferenceRepository(db),

          chapterRepo: ChapterRepository(db),

          manuscriptRepo: ManuscriptRepository(db),

          diagnosisCommitter: DiagnosisCommitter(
            sessionRepo: sessionRepo,

            stateRepo: stateRepo,

            diagnosisRepo: diagnosisRepo,

            studentModelRepo: studentModelRepo,

            referenceRepo: refRepo,

            chapterRepo: chapterRepo,

            outlineRepo: outlineRepo,
          ),

          material: const MaterialCapabilityImpl(),
        ),

        diagnosisFlowHandler: DiagnosisFlowHandler(
          sessionRepo: sessionRepo,
          stateRepo: stateRepo,
          diagnosisRepo: diagnosisRepo,
          studentModelRepo: studentModelRepo,
          referenceRepo: ReferenceRepository(db),
          chapterRepo: ChapterRepository(db),
          teacherSuggestionRepo: TeacherSuggestionRepository(db),
          llmClient: fake,

          messageInjector: MessageInjector(
            sessionRepo: sessionRepo,

            diagnosisRepo: DiagnosisRepository(db),

            studentModelRepo: StudentModelRepository(db),

            referenceRepo: ReferenceRepository(db),

            chapterRepo: ChapterRepository(db),

            manuscriptRepo: ManuscriptRepository(db),

            diagnosisCommitter: DiagnosisCommitter(
              sessionRepo: sessionRepo,

              stateRepo: stateRepo,

              diagnosisRepo: diagnosisRepo,

              studentModelRepo: studentModelRepo,

              referenceRepo: refRepo,

              chapterRepo: chapterRepo,

              outlineRepo: outlineRepo,
            ),

            material: const MaterialCapabilityImpl(),
          ),
          diagnosisCommitter: DiagnosisCommitter(
            sessionRepo: sessionRepo,
            stateRepo: stateRepo,
            diagnosisRepo: diagnosisRepo,
            studentModelRepo: studentModelRepo,
            referenceRepo: refRepo,
            chapterRepo: chapterRepo,
            outlineRepo: outlineRepo,
          ),
          diagnosis: const DiagnosisCapabilityImpl(),
          genUi: const GenUiParser(),
        ),
      );

      String? finalDisplay;
      await service.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (display, _) => finalDisplay = display,
          onError: (e) => throw Exception('onError: $e'),
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
        ),
      );

      // 大纲实体 + 印象落库（懒加载服务走通即证明装配即可用）
      final entities = await outlineRepo.listEntities(manuscriptId);
      expect(entities, isNotEmpty, reason: 'O2: 懒加载服务下大纲提取应正常落库');
      final imps = await outlineRepo.listImpressions(entities.first.id);
      expect(imps, isNotEmpty, reason: 'O2: 实体印象应一并落库');
      // 展示层不含协议原文（[YS_ENTITY] 块已剥离）
      expect(finalDisplay, isNot(contains('[YS_ENTITY]')));
      expect(finalDisplay, isNot(contains('[/YS_ENTITY]')));
    });

    test('#13 未装配 outlineRepo → 懒加载返回 null，静默跳过不抛异常', () async {
      final msRepo = ManuscriptRepository(db);
      final chapterRepo = ChapterRepository(db);
      final refRepo = ReferenceRepository(db);

      final manuscriptId = await msRepo.createManuscript(title: 'O2 无装配手稿');
      final chapterId = await chapterRepo.createChapter(
        manuscriptId,
        title: '第一章',
        content: '正文内容',
      );
      await refRepo.addReference(
        sessionId,
        'chapter',
        chapterId,
        isPrimary: true,
      );

      // 与 #12 相同的协议响应，但 ChatService 不装配 outlineRepo
      final response =
          '诊断完成。'
          '\n[YS_DIAGNOSIS]'
          '\n{"syndromes":[{"syndrome_id":"s1","name":"叙事含糊","severity":"L2","evidence":[],"explanation":"测试"}],"suggested_actions":[],"confidence":0.8}'
          '\n[/YS_DIAGNOSIS]'
          '\n[YS_ENTITY]'
          '\n{"entities":[{"type":"character","key":"王建国","aliases":[],"impressions":[{"text":"巷口守夜人"}]}]}'
          '\n[/YS_ENTITY]';

      final fake = FakeLlmClient(
        response,
        subsequentResponse: '建议：先练一段聚焦动作的短句。',
      );
      final service = ChatService(
        sessionRepo: sessionRepo,
        stateRepo: stateRepo,
        diagnosisRepo: diagnosisRepo,
        referenceRepo: refRepo,
        llmClient: fake,

        messageInjector: MessageInjector(
          sessionRepo: sessionRepo,

          diagnosisRepo: DiagnosisRepository(db),

          studentModelRepo: StudentModelRepository(db),

          referenceRepo: ReferenceRepository(db),

          chapterRepo: ChapterRepository(db),

          manuscriptRepo: ManuscriptRepository(db),

          diagnosisCommitter: DiagnosisCommitter(
            sessionRepo: sessionRepo,

            stateRepo: stateRepo,

            diagnosisRepo: diagnosisRepo,

            studentModelRepo: studentModelRepo,

            referenceRepo: refRepo,

            chapterRepo: chapterRepo,
          ),

          material: const MaterialCapabilityImpl(),
        ),

        diagnosisFlowHandler: DiagnosisFlowHandler(
          sessionRepo: sessionRepo,
          stateRepo: stateRepo,
          diagnosisRepo: diagnosisRepo,
          studentModelRepo: studentModelRepo,
          referenceRepo: ReferenceRepository(db),
          chapterRepo: ChapterRepository(db),
          teacherSuggestionRepo: TeacherSuggestionRepository(db),
          llmClient: fake,

          messageInjector: MessageInjector(
            sessionRepo: sessionRepo,

            diagnosisRepo: DiagnosisRepository(db),

            studentModelRepo: StudentModelRepository(db),

            referenceRepo: ReferenceRepository(db),

            chapterRepo: ChapterRepository(db),

            manuscriptRepo: ManuscriptRepository(db),

            diagnosisCommitter: DiagnosisCommitter(
              sessionRepo: sessionRepo,

              stateRepo: stateRepo,

              diagnosisRepo: diagnosisRepo,

              studentModelRepo: studentModelRepo,

              referenceRepo: refRepo,

              chapterRepo: chapterRepo,
            ),

            material: const MaterialCapabilityImpl(),
          ),
          diagnosisCommitter: DiagnosisCommitter(
            sessionRepo: sessionRepo,
            stateRepo: stateRepo,
            diagnosisRepo: diagnosisRepo,
            studentModelRepo: studentModelRepo,
            referenceRepo: refRepo,
            chapterRepo: chapterRepo,
          ),
          diagnosis: const DiagnosisCapabilityImpl(),
          genUi: const GenUiParser(),
        ),
      );

      String? finalDisplay;
      await service.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (display, _) => finalDisplay = display,
          onError: (e) => throw Exception('onError: $e'),
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
        ),
      );

      // 未装配时实体不应落库（静默跳过），主流程不受影响
      final entities = await OutlineRepository(db).listEntities(manuscriptId);
      expect(entities, isEmpty, reason: 'O2: 未装配 outlineRepo 时应静默跳过提取');
      expect(finalDisplay, isNotNull);
    });
  });

  // ─────────────────────────────────────────────────────────────
  // 特征化测试：完整迁移路径序列（P0→P1→P2→P3→P4）
  //
  // 目的：钉住"渐进式阶段迁移"的完整路径，不是单步规则。
  //      未来如果要改状态机架构，这个测试会告诉你"改之前行为是什么"。
  // ─────────────────────────────────────────────────────────────
  group('特征化测试：完整迁移路径序列', () {
    test('P0 → P1 → P2 → P3 → P4 渐进式迁移', () async {
      // 初始状态：P0 + N3
      await setTeachingState(
        phase: TeachingPhase.p0Engage,
        level: BeginnerLevel.n3Diagnose,
      );

      // ── 第 1 轮：AI 建议 P0→P1 ──
      final svc1 = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P1_WORLD')),
      );
      await svc1.sendMessage(
        sessionId,
        '帮我诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p0Engage,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他把那段话读了两遍，指节在桌沿慢慢收紧，没有立刻动笔。',
        ),
      );
      var ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p1World.value,
        reason: '第1轮后应从 P0 迁移到 P1',
      );

      // ── 第 2 轮：AI 建议 P1→P2 ──
      final svc2 = buildChatService(
        FakeLlmClient(
          buildDiagnosisResponse(suggestedPhase: 'P2_PRACTICE_LOOP'),
        ),
      );
      await svc2.sendMessage(
        sessionId,
        '继续诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p1World,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他把那段话读了两遍，指节在桌沿慢慢收紧，没有立刻动笔。',
        ),
      );
      ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p2PracticeLoop.value,
        reason: '第2轮后应从 P1 迁移到 P2',
      );

      // ── 第 3 轮：AI 建议 P2→P3 ──
      final svc3 = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING')),
      );
      await svc3.sendMessage(
        sessionId,
        '再诊断一次',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p2PracticeLoop,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他把那段话读了两遍，指节在桌沿慢慢收紧，没有立刻动笔。',
        ),
      );
      ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p3Training.value,
        reason: '第3轮后应从 P2 迁移到 P3',
      );

      // ── 第 4 轮：AI 建议 P3→P4 ──
      final svc4 = buildChatService(
        FakeLlmClient(buildDiagnosisResponse(suggestedPhase: 'P4_REVIEW')),
      );
      await svc4.sendMessage(
        sessionId,
        '最后诊断',
        SendMessageCallbacks(
          onStream: (_) {},
          onComplete: (_, __) {},
          onError: (_) {},
        ),
        const SendMessageOptions(
          phase: TeachingPhase.p3Training,
          attitude: AttitudeLevel.gentle,
          chapterFullText: '他把那段话读了两遍，指节在桌沿慢慢收紧，没有立刻动笔。',
        ),
      );
      ts = await stateRepo.getTeachingState(sessionId);
      expect(
        ts?.currentPhase,
        TeachingPhase.p4Review.value,
        reason: '第4轮后应从 P3 迁移到 P4',
      );
    });
  });

  // ── P0-a 锚定探针接线（`anchor_probe.dart` 的唯一生产调用点）──
  //
  // 这一组测的是**「有没有被调用」**，不是「锚定算得对不对」——
  // 后者由 `test/anchor_probe_test.dart`（18 项）+ `test/p0_verify_test.dart`（40 项）负责。
  // 分开的理由：`anchor.dart` 曾经 40 项全绿却全 `lib/` 零调用，
  // 测试只证明函数对，不证明有人调。

  group('P0-a 锚定探针接线', () {
    setUp(() => AnchorProbeLog.instance.clear());

    test('#9 不传 chapterContent ⇒ 记 skipped，不假装测过', () async {
      final resp = buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING');
      final chatService = buildChatService(FakeLlmClient(resp));

      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: resp,
      );

      final report = AnchorProbeLog.instance.latest;
      expect(report, isNotNull, reason: '探针未被调用 ⇒ 接线丢失（本组唯一的守门项）');
      expect(report!.measured, isFalse);
      expect(report.skippedReason, kAnchorSkipNoSource);
      // 未测时不许给出比率
      expect(report.aer, isNull);
    });

    test('#10 传 chapterContent ⇒ 真引文锚上、编造引文判 fail', () async {
      const src = '他握紧了青玉牌，指节发白。窗外的雪落了一夜，没有人说话。';
      final resp =
          '诊断完成。\n[YS_DIAGNOSIS]\n'
          '{"syndromes":['
          '{"syndrome_id":"P001","name":"a","severity":"L2",'
          '"evidence":["他握紧了青玉牌，指节发白"],"explanation":"x"},'
          '{"syndrome_id":"P002","name":"b","severity":"L2",'
          '"evidence":["他曾把青玉牌摔在地上，碎了"],"explanation":"y"}'
          '],"suggested_actions":[],"confidence":0.8}\n[/YS_DIAGNOSIS]';

      final chatService = buildChatService(FakeLlmClient(resp));
      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: resp,
        chapterContent: src,
      );

      final report = AnchorProbeLog.instance.latest!;
      expect(report.measured, isTrue);
      expect(report.evidenceCount, 2);
      expect(report.aggregate.okCount, 1);
      expect(report.aggregate.failCount, 1);
      expect(report.aer, 0.5);
      // 按症候归档，能回答「是哪一条的引文锚不上」
      expect(report.bySyndrome['P002']!.single.status, AnchorStatus.fail);
    });

    test('#11 探针异常不阻断落库（旁路纪律）', () async {
      // 用一条只含空白 evidence 的响应：探针应照常返回、不抛、不挡 commit。
      final resp = buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING');
      final chatService = buildChatService(FakeLlmClient(resp));

      final messageId = await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: resp,
        chapterContent: '他握紧了青玉牌，指节发白。',
      );

      expect(messageId, isNotEmpty, reason: '探针不得影响 commit 返回值');
      // `evidence: []` ⇒ 已测但 0 条引文：AER 未测（分母 0），不是 0 分。
      final report = AnchorProbeLog.instance.latest!;
      expect(report.measured, isTrue);
      expect(report.evidenceCount, 0);
      expect(report.aer, isNull);
    });

    // ⚠️ 为什么必须有这两条：`evidence` 在设计上不落库（active_problem 无该列 /
    //    diagnosis_summary 只有聚合 / messages 已剥协议块）⇒ 不落这一条，样本
    //    就是**永久**丢失。而「能序列化」不等于「写进去了」—— 上一轮我刚在
    //    「函数对 ≠ 有人调」上栽过一次，这一层不能再靠推理。
    test('#12 注入埋点仓储 ⇒ 明细真的落库，且不含比率', () async {
      const src = '他握紧了青玉牌，指节发白。窗外的雪落了一夜，没有人说话。';
      final resp =
          '诊断完成。\n[YS_DIAGNOSIS]\n'
          '{"syndromes":['
          '{"syndrome_id":"P001","name":"a","severity":"L2",'
          '"evidence":["他握紧了青玉牌，指节发白"],"explanation":"x"},'
          '{"syndrome_id":"P002","name":"b","severity":"L2",'
          '"evidence":["他曾把青玉牌摔在地上，碎了"],"explanation":"y"}'
          '],"suggested_actions":[],"confidence":0.8}\n[/YS_DIAGNOSIS]';
      final pilotRepo = PilotMetricsRepository(db);
      final chatService = buildChatService(
        FakeLlmClient(resp),
        pilotMetricsRepo: pilotRepo,
      );

      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: resp,
        chapterContent: src,
      );

      final rows = await pilotRepo.listByType(PilotEventTypes.anchorProbe);
      expect(rows.length, 1, reason: '一次诊断落一条明细，不是每条引文一条');
      final payload = jsonDecode(rows.single.payload) as Map<String, dynamic>;
      expect(payload['v'], kAnchorPayloadVersion);
      // 明细齐全：两条引文都在，且能看出哪条锚不上
      final items = (payload['items'] as List).cast<Map<String, dynamic>>();
      expect(items.length, 2);
      expect(payload['n'], 2);
      expect(items.map((e) => e['s']), containsAll(<String>['P001', 'P002']));
      expect(items.map((e) => e['k']).toSet().length, 2, reason: '一真一假应给出不同裁决');
      // ★ 比率不入库：凭证是明细，比率由明细现算
      expect(payload.containsKey('aer'), isFalse);
    });

    test('#13 未测也落库（skip 行是「没拿到原文」的唯一证据）', () async {
      final resp = buildDiagnosisResponse(suggestedPhase: 'P3_TRAINING');
      final pilotRepo = PilotMetricsRepository(db);
      final chatService = buildChatService(
        FakeLlmClient(resp),
        pilotMetricsRepo: pilotRepo,
      );

      await chatService.commitDiagnosisFromContent(
        sessionId: sessionId,
        fullContent: resp,
      );

      final rows = await pilotRepo.listByType(PilotEventTypes.anchorProbe);
      expect(rows.length, 1);
      final payload = jsonDecode(rows.single.payload) as Map<String, dynamic>;
      expect(payload['skip'], kAnchorSkipNoSource);
      expect(payload.containsKey('items'), isFalse);
      // 未测不得落成 0 分
      expect(payload.containsKey('aer'), isFalse);
    });
  });
}
