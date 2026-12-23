// ─────────────────────────────────────────────────────────────
// ADR-C105 A10 — `training_results` 落库端到端
//
// 立项依据（实测）：本批之前 `git grep -c "trainingResultRepo" -- test` = **0**
// ⇒ 测试态 `_trainingResultRepo` **恒为 null** ⇒ `_persistTrainingResult`
// **永不执行**。生产/测试行为分叉：接线若断，生产静默跳过落库，
// 而**没有任何测试会变红**。
//
// 本文件补四件（正 + 反 + 反 + 回退）：
//   1. 正向：装配仓储 ⇒ feedback 子阶段落库 1 行，`result` 与**协议判定**一致
//   2. 反证：**不**装配仓储 ⇒ 不落库（锁定 X-041c「可选依赖」语义）
//   3. 反证：非 feedback 子阶段 ⇒ 早退，不落库
//   4. 回退：`trainingResult == null` ⇒ 走 displayContent 关键词表（Tier 2）
//      + 无关键词 ⇒ 不落库（null 语义 = 不计通过）
//
// 说明：判定值刻意用 `parseTrainingProtocol(...)!.result` 取——
// 与生产 `_parseAndValidate:730` 同一取值方式，锁定「协议判定 → 落库」整条链。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals, unnecessary_underscores

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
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
import 'package:writingcoach/contracts/service_ports_registry.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show MaterialCapabilityImpl;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks;
import 'package:writingcoach/services/chat_training_parser.dart'
    show parseTrainingProtocol;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_drop_log.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/interaction_event_port_adapter.dart';
import 'package:writingcoach/services/interaction_event_service.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 训练反馈路径不应触达 LLM；一旦触达即 fail（而非静默发真实请求）。
class _UnusedLlmClient extends LlmClient {
  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    fail('handleTrainingResult 不应发起 LLM 调用');
  }
}

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TrainingResultRepository trainingRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // 批 3 端口倒置：仓储经注册表取埋点适配器，否则 record 落空实现。
    bindInteractionEventPort(const InteractionEventPortAdapter());
    sessionRepo = SessionRepository(db);
    trainingRepo = TrainingResultRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() async => db.close());

  // 埋点注入口是**全局静态**（interaction_event_service.dart）⇒ 用例间必须复位，
  // 否则上一个用例的 sender 会把下一个用例的 training_completed 计数串味。
  tearDown(() {
    resetServicePortsForTest();
    InteractionEventService.debugConfiguredOverride = null;
    InteractionEventService.debugSenderOverride = null;
    InteractionEventService.debugEndpointOverride = null;
    InteractionEventService.debugKeyOverride = null;
  });

  /// 手工组装 DiagnosisFlowHandler（仅训练反馈路径所需依赖）。
  DiagnosisFlowHandler buildHandler({required bool withTrainingResultRepo}) {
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

    return DiagnosisFlowHandler(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      teacherSuggestionRepo: TeacherSuggestionRepository(db),
      llmClient: _UnusedLlmClient(),
      diagnosisCommitter: committer(),
      messageInjector: injector(),
      diagnosis: const DiagnosisCapabilityImpl(),
      genUi: const GenUiParser(),
      // A10 的被测开关：装配与否决定落库分支是否可达
      trainingResultRepo: withTrainingResultRepo ? trainingRepo : null,
    );
  }

  /// 模型原始回复：正文 + `[YS_TRAINING]` 协议块（prompt 要求的输出形态）
  const rawWithProtocol =
      '这次改得还是太急。\n[YS_TRAINING]\n'
      '{"result":"partial","reason":"方向对了，细节还要打磨"}\n'
      '[/YS_TRAINING]';

  SendMessageCallbacks cb({void Function(TrainingResult)? onResult}) =>
      SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (_, __) {},
        onError: (_) {},
        onTrainingResult: onResult,
      );

  // ── T-20261202-06 §6.1 的观测口径 ──────────────────────────────
  //
  // ⚠️ 口径订正（施工实测）：`InteractionEventService.record` 是 fire-and-forget
  // 的**云端 POST**，本地**没有** interaction_events 表 ⇒ 报批稿 §6.1 写的
  // 「读 interaction_events 表按 event_type 计数」在本仓不成立。唯一可观测口
  // 是该服务自带的注入口（debugSenderOverride）：未注入时 record 恒 no-op，
  // 任何「读表 = 0 行」的断言都是假绿（恒真）。
  //
  /// 注入埋点捕获器，返回「已发出的事件类型（按发送顺序）」读取函数。
  List<String> Function() spyInteractionEvents() {
    final types = <String>[];
    InteractionEventService.debugConfiguredOverride = true;
    InteractionEventService.debugEndpointOverride =
        'https://endpoint.example.host';
    InteractionEventService.debugKeyOverride = 'wbpk_test_key';
    InteractionEventService.debugSenderOverride = (uri, headers, body) async {
      for (final row in jsonDecode(utf8.decode(body)) as List) {
        types.add((row as Map<String, dynamic>)['event_type'] as String);
      }
      return 201;
    };
    return () => types;
  }

  /// 等 fire-and-forget 的埋点落地（record 内部 `unawaited(_send(...))`）。
  Future<void> settleEvents() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  /// 读回 `teaching_state.current_subphase`（N1 的观测口径）。
  Future<String?> readSubphase() async {
    final row = await (db.select(
      db.teachingState,
    )..where((t) => t.sessionId.equals(sessionId))).getSingleOrNull();
    return row?.currentSubphase;
  }

  test(
    '★#1 装配仓储 + feedback ⇒ training_results 落库 1 行，result 与协议判定一致',
    () async {
      final handler = buildHandler(withTrainingResultRepo: true);
      TrainingResult? callbackResult;

      // 与生产 _parseAndValidate:730 同一取值方式（协议优先）
      final resolved = parseTrainingProtocol(rawWithProtocol)!.result;
      expect(resolved, TrainingResult.partial, reason: '前置：协议块能被解析出来');

      await handler.handleTrainingResult(
        sessionId: sessionId,
        currentSubphase: TeachingSubphase.feedback,
        displayContent: '这次改得还是太急。',
        userContent: '他攥紧拳头，指节发白。',
        trainingSyndromeId: 'P001',
        activeProblems: const [],
        callbacks: cb(onResult: (r) => callbackResult = r),
        trainingResult: resolved,
        selfAssessment: const TrainingSelfAssessment(
          confidenceRating: 4,
          explanationText: '因为主语要明确。我删掉了情绪词。',
          transferText: '换成对话我会先写动作。',
          userRating: 'good',
        ),
      );

      final rows = await trainingRepo.queryBySession(sessionId);
      expect(rows.length, 1, reason: '装配了仓储就必须落库——这正是此前无守护的接缝');
      expect(rows.single.result, 'partial');
      expect(rows.single.syndromeId, 'P001');
      expect(rows.single.userContent, '他攥紧拳头，指节发白。');
      expect(rows.single.taskType, 'rewrite', reason: '无建议追溯时回落默认任务类型');
      expect(rows.single.confidenceRating, 4);
      expect(rows.single.explanationText, '因为主语要明确。我删掉了情绪词。');
      expect(rows.single.transferText, '换成对话我会先写动作。');
      expect(rows.single.userRating, 'good');
      expect(callbackResult, TrainingResult.partial);
    },
  );

  test('反证 #2 未装配仓储 ⇒ 不落库且不抛错（X-041c 可选依赖语义）', () async {
    final handler = buildHandler(withTrainingResultRepo: false);

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '这次改得还是太急。',
      userContent: '他攥紧拳头，指节发白。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: TrainingResult.partial,
    );

    expect(
      await trainingRepo.queryBySession(sessionId),
      isEmpty,
      reason: '可选依赖未装配 ⇒ 跳过落库（而非报错）',
    );
  });

  test('反证 #3 非 feedback 子阶段 ⇒ 早退，不落库', () async {
    final handler = buildHandler(withTrainingResultRepo: true);

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: null,
      displayContent: '这次改得还是太急。',
      userContent: '他攥紧拳头，指节发白。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: TrainingResult.partial,
    );

    expect(await trainingRepo.queryBySession(sessionId), isEmpty);
  });

  // ── T-20261205-05：解析不出结果**不许静默**（带 reject 码 + 进程内计数 + 钩子）──
  //
  // 为什么这条能红：改前 `resolvedResult == null` 分支只有一句固定文案 debugPrint，
  //   既无计数也无码 ⇒ 本用例的 `trainingDropCounters` 断言必为 null、钩子必为空。
  test('T-20261205-05 · 解析不出结果 ⇒ 计数 + reject 码留痕（不静默）', () async {
    TrainingDropTrace.reset();
    final seen = <String>[];
    TrainingDropTrace.onDrop = (code, detail) => seen.add(code);
    addTearDown(() {
      TrainingDropTrace.onDrop = null;
      TrainingDropTrace.reset();
    });

    // AC1：reject 留痕必须在 console 文案里可观测。覆写 debugPrint 收集到局部表，
    // 用例结束后还原，避免污染其它用例。
    final printed = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      printed.add(message ?? '');
    };
    addTearDown(() => debugPrint = originalDebugPrint);

    final handler = buildHandler(withTrainingResultRepo: true);

    // 臂 1：非空但无任何判定信号 ⇒ R2_TWO_TIER_NULL
    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '嗯，我们再看看别的段落。',
      userContent: '他很生气。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: null,
    );
    expect(
      TrainingDropTrace.counters[TrainingDropTrace.twoTierNull],
      1,
      reason: '非空 displayContent 但两级判定皆空 ⇒ R2 计数 +1',
    );
    expect(seen, [
      TrainingDropTrace.twoTierNull,
    ], reason: '钩子必须被回调（不装配钩子时行为不变）');

    // 臂 2：displayContent 只剩空白 ⇒ R1_EMPTY_DISPLAY
    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '   \n ',
      userContent: '他很生气。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: null,
    );
    expect(
      TrainingDropTrace.counters[TrainingDropTrace.emptyDisplay],
      1,
      reason: '空 displayContent ⇒ R1 计数 +1（与 R2 分开分桶）',
    );
    expect(seen, [
      TrainingDropTrace.twoTierNull,
      TrainingDropTrace.emptyDisplay,
    ]);

    // AC1 日志文案：两个弃码各命中 1 行 `[Training][REJECT:<code>]`。
    // 码名走 TrainingDropTrace 常量拼接，不硬编码字面量，改码名时不断链。
    final twoTierLogs = printed
        .where(
          (l) =>
              l.contains('[Training][REJECT:${TrainingDropTrace.twoTierNull}]'),
        )
        .toList();
    final emptyLogs = printed
        .where(
          (l) => l.contains(
            '[Training][REJECT:${TrainingDropTrace.emptyDisplay}]',
          ),
        )
        .toList();
    expect(twoTierLogs, hasLength(1), reason: 'R2 弃码必须留 1 行 reject 日志（不静默）');
    expect(emptyLogs, hasLength(1), reason: 'R1 弃码必须留 1 行 reject 日志（不静默）');

    // 语义不变：丢弃仍不落库、不回调 onTrainingResult
    expect(
      await trainingRepo.queryBySession(sessionId),
      isEmpty,
      reason: '无判定不伪造 —— 仍不写 training_results',
    );
  });

  test('#4 trainingResult 为 null ⇒ 回退 displayContent 关键词表（Tier 2）', () async {
    final handler = buildHandler(withTrainingResultRepo: true);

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
    expect(rows.length, 1);
    expect(rows.single.result, 'failed', reason: '协议缺失时回退关键词表，行为不变');
  });

  test('#5 trainingResult 为 null 且正文无关键词 ⇒ 不落库（null = 不计通过）', () async {
    final handler = buildHandler(withTrainingResultRepo: true);

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '我们接着聊聊下一段怎么改。',
      userContent: '他很生气。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: null,
    );

    expect(
      await trainingRepo.queryBySession(sessionId),
      isEmpty,
      reason: '无命中 ⇒ null ⇒ 不写 history、不落 training_results（ADR-C100 既有语义）',
    );
  });

  // ─────────────────────────────────────────────────────────────
  // T-20261202-06 §6.1 / 缺陷 1：解析为 null 分支（N1 主判据 + N2 成对 + N3 抗诱）
  //
  // 缺陷：`handleTrainingResult` 原来 `if (resolvedResult == null) return;`
  // 把 TH/TR 落库、training_completed 埋点、onTrainingResult 回调**一起跳过**
  // ⇒ 用户练了、看到反馈，成长页与云端零痕迹（静默丢弃）。
  // 修复只补「别静默」：留痕（debugPrint）+ 重置 feedback 子阶段收尾；
  // **仍不发 training_completed、也不回调**（无判定时伪造会污染训练语义）。
  // ─────────────────────────────────────────────────────────────

  test('★N1 解析为 null ⇒ 重置 feedback 子阶段（原实现直接 return ⇒ 子阶段残留）', () async {
    final handler = buildHandler(withTrainingResultRepo: true);
    // 前置：模拟「训练已提交、模型反馈解析不出判定」的现场
    await TeachingStateRepository(
      db,
    ).updateSubphase(sessionId, TeachingSubphase.feedback.value);
    expect(
      await readSubphase(),
      TeachingSubphase.feedback.value,
      reason: '前置：子阶段已置 FEEDBACK',
    );

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      // 既无 [YS_TRAINING] 块、正文也无关键词命中 ⇒ resolvedResult == null
      displayContent: '我们接着聊聊下一段怎么改。',
      userContent: '他很生气。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(),
      trainingResult: null,
    );

    expect(
      await readSubphase(),
      isNull,
      reason: 'C5：null 分支必须重置子阶段，否则残留会把下一轮训练连续挡掉',
    );
  });

  test('N2 成对 · 解析成功 ⇒ 回调 1 次 + training_completed 1 次 + 子阶段重置', () async {
    final events = spyInteractionEvents();
    final handler = buildHandler(withTrainingResultRepo: true);
    await TeachingStateRepository(
      db,
    ).updateSubphase(sessionId, TeachingSubphase.feedback.value);
    var callbackCount = 0;
    TrainingResult? callbackResult;

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '这次改得还是太急。',
      userContent: '他攥紧拳头，指节发白。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(
        onResult: (r) {
          callbackCount++;
          callbackResult = r;
        },
      ),
      trainingResult: TrainingResult.passed,
    );
    await settleEvents();

    expect(callbackCount, 1, reason: '正常分支不许被 null 分支的改动吃掉');
    expect(callbackResult, TrainingResult.passed);
    expect(
      events().where((t) => t == 'training_completed').length,
      1,
      reason: '正常分支照常发 training_completed（埋点语义零变更）',
    );
    expect(await trainingRepo.queryBySession(sessionId), hasLength(1));
    expect(await readSubphase(), isNull, reason: '正常分支此前也会重置子阶段，行为不变');
  });

  test('N3 抗诱 · null 分支不回调、不发 training_completed（不许伪造记录）', () async {
    final events = spyInteractionEvents();
    final handler = buildHandler(withTrainingResultRepo: true);
    var callbackCount = 0;

    await handler.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: TeachingSubphase.feedback,
      displayContent: '我们接着聊聊下一段怎么改。',
      userContent: '他很生气。',
      trainingSyndromeId: 'P001',
      activeProblems: const [],
      callbacks: cb(onResult: (_) => callbackCount++),
      trainingResult: null,
    );
    await settleEvents();

    expect(callbackCount, 0, reason: '无判定结果不许伪造回调');
    expect(
      events().where((t) => t == 'training_completed'),
      isEmpty,
      reason: 'null 分支不发事件，否则「判了」与「判不出」混成一件事',
    );
    expect(await trainingRepo.queryBySession(sessionId), isEmpty);
  });
}
