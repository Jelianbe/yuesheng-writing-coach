// ─────────────────────────────────────────────────────────────
// T-20261214-06 认知层偏差闸门（方案甲最小改动集 a/b/c/e）
//
// 被守护的分流：诊断 JSON 顶层 `blocking_layer` 标 `cognitive`（作者对写作的
// 理解本身有偏差）时，长短链都跳过症候落库 / 摘要卡 / 阶段迁移 / 画像 /
// recordDiagnosed，仍走现有 teacher 教学通道；其余层级走原落库路径。
//
// 断言可回红：
//   · 去掉长短链 cognitive 分支 ⇒ cognitive 用例仍落症候/摘要卡（红）；
//   · 改坏白名单默认值 ⇒ 旧 JSON 回归用例读到非 none（红）；
//   · 去掉 validator 透传 ⇒ 短链 cognitive 经 validator 重建后丢层级（红）。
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
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show DiagnosisCapabilityImpl, parseDiagnosis;
import 'package:writingcoach/services/diagnosis_validator.dart'
    show validateDiagnosisOutput;
import 'package:writingcoach/services/genui_parser.dart' show GenUiParser;
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 记录 teacher 通道 LLM 调用次数（诊断正文来自入参，链路里唯一 LLM 即 teacher）。
class CountingLlm extends LlmClient {
  CountingLlm(this._response);
  final String _response;
  int streamChatCalls = 0;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    streamChatCalls++;
    if (_response.isNotEmpty) {
      callback(LlmStreamResponse(content: _response, isDone: false));
    }
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

const _p0Options = SendMessageOptions(
  phase: TeachingPhase.p0Engage,
  attitude: AttitudeLevel.gentle,
);

/// 组装诊断块文本。[blockingLayer] 为 null 时不写该字段（旧夹具回归）。
String diagText(String? blockingLayer, String severity, {bool empty = false}) {
  final syndrome = empty
      ? '[]'
      : '[{"syndrome_id":"s1","name":"叙事含糊","severity":"$severity",'
            '"evidence":[],"explanation":"测试"}]';
  final layer = blockingLayer == null
      ? ''
      : ',"blocking_layer":"$blockingLayer"';
  return '诊断完成。\n[YS_DIAGNOSIS]\n'
      '{"syndromes":$syndrome,"suggested_actions":[],'
      '"confidence":0.8$layer}\n[/YS_DIAGNOSIS]';
}

void main() {
  // ── 组 1：parser 六值透传 / 缺失 / 非法 ──────────────────────────
  group('1 parser 解析 blocking_layer', () {
    for (final layer in [
      'cognitive',
      'text',
      'structure',
      'character',
      'plot',
      'none',
    ]) {
      test('六值透传：`$layer` 原样保留且不记 note', () {
        final r = parseDiagnosis(diagText(layer, 'L1'));
        expect(r.diagnosis, isNotNull);
        expect(r.diagnosis!.blockingLayer, layer);
        expect(r.notes, isNot(contains('blocking_layer_dropped')));
      });
    }

    test('缺失 → none 且不留 blocking_layer 观测码（旧诊断 JSON 回归）', () {
      final r = parseDiagnosis(diagText(null, 'L1'));
      expect(r.diagnosis, isNotNull);
      expect(r.diagnosis!.blockingLayer, 'none');
      expect(
        r.notes,
        isNot(contains('blocking_layer_dropped')),
        reason: '字段缺失不得留层级观测码（其余既有 note 与本字段无关）',
      );
    });

    test('越界字符串 → none 且记 blocking_layer_dropped，整块不拒', () {
      final r = parseDiagnosis(diagText('paragraph', 'L1'));
      expect(r.diagnosis, isNotNull, reason: '非法层级不得拒绝整块诊断');
      expect(r.diagnosis!.blockingLayer, 'none');
      expect(r.notes, contains('blocking_layer_dropped'));
    });

    test('非字符串（数字）→ none 且记观测码', () {
      final text =
          '诊断完成。\n[YS_DIAGNOSIS]\n'
          '{"syndromes":[],"suggested_actions":[],"confidence":0.8,'
          '"blocking_layer":123}\n[/YS_DIAGNOSIS]';
      final r = parseDiagnosis(text);
      expect(r.diagnosis, isNotNull);
      expect(r.diagnosis!.blockingLayer, 'none');
      expect(r.notes, contains('blocking_layer_dropped'));
    });
  });

  // ── 组 2：validator 重建透传 + 漂移 warning ─────────────────────
  group('2 validator 第二层重建', () {
    Map<String, dynamic> baseJson(String? layer) {
      final j = <String, dynamic>{
        'syndromes': [
          {
            'syndrome_id': 'P010',
            'name': '铺垫缺失',
            'severity': 'L2',
            'evidence': ['证据一'],
            'explanation': '说明文字',
          },
        ],
        'suggested_actions': ['动作一'],
        'confidence': 0.8,
      };
      if (layer != null) j['blocking_layer'] = layer;
      return j;
    }

    test('合法 cognitive 经 _mapToParsedDiagnosis 重建后层级保留', () {
      final r = validateDiagnosisOutput('正文', baseJson('cognitive'));
      expect(r.jsonValidation.valid, isTrue);
      expect(r.diagnosis, isNotNull);
      expect(r.diagnosis!.blockingLayer, 'cognitive');
    });

    test('越界取值 → valid 仍 true、降级 none 且 warning 留痕', () {
      final r = validateDiagnosisOutput('正文', baseJson('paragraph'));
      expect(r.jsonValidation.valid, isTrue, reason: '层级漂移非阻断');
      expect(r.diagnosis, isNotNull);
      expect(r.diagnosis!.blockingLayer, 'none');
      expect(
        r.jsonValidation.warnings.any((w) => w.contains('blocking_layer')),
        isTrue,
        reason: '取值漂移必须留痕，不得静默丢弃',
      );
    });

    test('缺失 → none 且不产漂移 warning', () {
      final r = validateDiagnosisOutput('正文', baseJson(null));
      expect(r.jsonValidation.valid, isTrue);
      expect(r.diagnosis!.blockingLayer, 'none');
      expect(
        r.jsonValidation.warnings.any((w) => w.contains('blocking_layer')),
        isFalse,
      );
    });
  });

  // ── 组 3-6：长短链分流夹具（内存 DB + 计数 LLM）────────────────
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late TeachingStateRepository stateRepo;
  late DiagnosisRepository diagnosisRepo;
  late StudentModelRepository studentModelRepo;
  late TeacherSuggestionRepository teacherSuggestionRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    stateRepo = TeachingStateRepository(db);
    diagnosisRepo = DiagnosisRepository(db);
    studentModelRepo = StudentModelRepository(db);
    teacherSuggestionRepo = TeacherSuggestionRepository(db);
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

  DiagnosisFlowHandler buildHandler(CountingLlm llm) => DiagnosisFlowHandler(
    sessionRepo: sessionRepo,
    stateRepo: stateRepo,
    diagnosisRepo: diagnosisRepo,
    studentModelRepo: studentModelRepo,
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    teacherSuggestionRepo: teacherSuggestionRepo,
    llmClient: llm,
    messageInjector: MessageInjector(
      sessionRepo: sessionRepo,
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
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

  Future<String> seedSession() async {
    final sid = await sessionRepo.createBlankSession();
    await stateRepo.updatePhase(sid, TeachingPhase.p0Engage.value);
    await stateRepo.updateBeginnerLevel(sid, BeginnerLevel.n3Diagnose.value);
    return sid;
  }

  /// 短链两步：parseAndPersist → commitDiagnosisAndSuggestions。
  Future<CountingLlm> runShortChain(String sid, String text) async {
    final llm = CountingLlm('');
    final handler = buildHandler(llm);
    final parsed = await handler.parseAndPersist(
      sessionId: sid,
      fullContent: text,
      inDiagnosisBlock: true,
      primaryRef: null,
      chapterContent: null,
      callbacks: SendMessageCallbacks(
        onStream: (_) {},
        onComplete: (fullContent, messageId) {},
        onError: (_) {},
      ),
      options: _p0Options,
    );
    if (parsed.aborted) return llm;
    await handler.commitDiagnosisAndSuggestions(
      sessionId: sid,
      diagnosis: parsed.diagnosis,
      messageId: parsed.messageId,
      primaryRef: null,
      teacherResult: parsed.teacherResult,
      rapidFire: false,
      flowBypassed: false,
      genuiComponents: parsed.genuiComponents,
    );
    return llm;
  }

  Future<Map<String, int>> cardCounts(String sid) async {
    final msgs = await sessionRepo.listMessages(sid);
    return {
      'summary': msgs.where((m) => m.messageType == 'diagnosis_summary').length,
      'result': msgs.where((m) => m.messageType == 'diagnosis_result').length,
      'upgrade': msgs.where((m) => m.messageType == 'phase_upgrade').length,
    };
  }

  test('3 短链 cognitive：不落症候/摘要卡，teacher 通道触发 1 次', () async {
    final sid = await seedSession();
    final llm = await runShortChain(sid, diagText('cognitive', 'L1'));

    expect(
      await diagnosisRepo.listDiagnosisHistory(sid),
      isEmpty,
      reason: '认知层不得写 diagnosis_results 新行',
    );
    expect(
      await diagnosisRepo.listActiveProblems(sid),
      isEmpty,
      reason: '认知层不得写 active_problems',
    );
    final cards = await cardCounts(sid);
    expect(cards['summary'], 0, reason: '认知层不产摘要卡');
    expect(cards['result'], 0, reason: '认知层不产症候卡');
    expect(llm.streamChatCalls, 1, reason: '认知层仍须走现有 teacher 通道');
  });

  test('4 短链对照 text：正常落 1 条症候 + 摘要卡', () async {
    final sid = await seedSession();
    final llm = await runShortChain(sid, diagText('text', 'L2'));

    expect(await diagnosisRepo.listDiagnosisHistory(sid), hasLength(1));
    expect(await diagnosisRepo.listActiveProblems(sid), hasLength(1));
    final cards = await cardCounts(sid);
    expect(cards['summary'], greaterThan(0), reason: '文字层走原落库路径须产摘要卡');
    expect(llm.streamChatCalls, 1, reason: 'L2 症候命中 teacher 门槛');
  });

  test('5 长链 cognitive：不落症候/摘要卡，teacher 触发 1 次', () async {
    final sid = await seedSession();
    final llm = CountingLlm('');
    await buildHandler(llm).commitDiagnosisFromContent(
      sessionId: sid,
      fullContent: diagText('cognitive', 'L1'),
      chapterContent: '本章正文材料',
    );

    expect(await diagnosisRepo.listDiagnosisHistory(sid), isEmpty);
    expect(await diagnosisRepo.listActiveProblems(sid), isEmpty);
    final cards = await cardCounts(sid);
    expect(cards['summary'], 0);
    expect(cards['result'], 0);
    expect(llm.streamChatCalls, 1, reason: '长链认知层仍触发 teacher');
  });

  test('6 旧夹具（无 blocking_layer）行为与改前一致：默认 none 走原路径', () async {
    final sid = await seedSession();
    final llm = await runShortChain(sid, diagText(null, 'L2'));

    expect(
      await diagnosisRepo.listDiagnosisHistory(sid),
      hasLength(1),
      reason: '缺省 none 不得改变原落库行为',
    );
    expect(await diagnosisRepo.listActiveProblems(sid), hasLength(1));
    final cards = await cardCounts(sid);
    expect(cards['summary'], greaterThan(0));
    expect(llm.streamChatCalls, 1);
  });
}
