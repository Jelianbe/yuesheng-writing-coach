// ─────────────────────────────────────────────────────────────
// editor_service_test — callEditorStream 测试
//
// 覆盖路径：
//   1. 成功：display + [YS_EDITOR] JSON → displayContent + observation
//   2. 无 [YS_EDITOR] 标记 → displayContent=原文，observation=null
//   3. [YS_EDITOR] 缺结束标记 → displayContent，observation=null
//   4. schema 校验失败（observations < 3）→ displayContent，observation=null
//   5. 硬限制失败（phenomenon 含判决词）→ displayContent，observation=null
//   6. LLM 抛异常 → 兜底文案，observation=null
//   7. 用户取消（DioExceptionType.cancel）→ 原样上抛（不写兜底文案）
//
// 设计（ADR-C88）：callEditorStream 改非流式（chatCompletionWithMeta），
// FakeLlmClient 继承 LlmClient override chatCompletionWithMeta 返回完整串
// （含 finish_reason，供截断用例注入 'length'）。
// onStream 不再回调（非流式无增量），displayContent 断言走返回值。
//
// ADR-C88 观测增强：新增失败留痕用例——F1/F2/F4 落 error_logs 且 stage 可区分，
// F3（用户取消）不落。error_logs 走真实 ErrorLogRepository（in-memory drift）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/services/editor_service.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';

/// Fake LLM 客户端：预设非流式响应（ADR-C88 非流式 + finish_reason 可注入）
class FakeLlmClient extends LlmClient {
  final String _fullResponse;
  final Exception? _error;
  final String? _finishReason;

  FakeLlmClient(this._fullResponse, {Exception? error, String? finishReason})
    : _error = error,
      _finishReason = finishReason;

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    if (_error != null) throw _error;
    return ChatCompletionResult(
      content: _fullResponse,
      finishReason: _finishReason,
    );
  }
}

/// 记录 messages 的 Fake LLM（用于断言 system 消息构造）
class RecordingLlmClient extends LlmClient {
  final String _fullResponse;
  List<ChatMessage> capturedMessages = [];

  RecordingLlmClient(this._fullResponse);

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    capturedMessages = messages;
    return ChatCompletionResult(content: _fullResponse, finishReason: 'stop');
  }
}

/// 记录每次请求的 maxTokens / extraBody 的 Fake LLM（AC-4 兜底重发断言）。
class RecordingFallbackLlm extends LlmClient {
  final List<ChatCompletionResult> _responses;
  final List<({int? maxTokens, Map<String, dynamic>? extraBody})> calls = [];
  int _i = 0;

  RecordingFallbackLlm(this._responses);

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    calls.add((maxTokens: maxTokens, extraBody: extraBody));
    return _responses[_i++];
  }
}

/// 合法 EditorResult JSON（3 条 observation）
const String kValidEditorJson = '''{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "character_agency",
      "dimension_name": "人物能动性",
      "phenomenon": "主角缺乏主动选择",
      "evidence": ["第3段被动反应"],
      "reader_impact": "读者难以代入",
      "observation_visibility": "pronounced",
      "intent_alignment": "against"
    },
    {
      "dimension": "pacing_control",
      "dimension_name": "节奏控制",
      "phenomenon": "场景推进偏快",
      "evidence": ["第5段跳跃"],
      "reader_impact": "情绪未充分铺垫",
      "observation_visibility": "moderate",
      "intent_alignment": "unclear"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话动态",
      "phenomenon": "对话信息密度高",
      "evidence": ["对话段落"],
      "reader_impact": "信息过载",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "整体有潜力",
  "strengths": ["意象独特"]
}''';

/// schema 失败 JSON（observations 只有 2 条，需要 >= 3）
const String kSchemaFailJson = '''{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "character_agency",
      "dimension_name": "人物能动性",
      "phenomenon": "现象",
      "evidence": ["证据"],
      "reader_impact": "影响",
      "observation_visibility": "pronounced",
      "intent_alignment": "against"
    }
  ],
  "overall_impression": "整体印象",
  "strengths": ["优点"]
}''';

/// 硬限制失败 JSON（phenomenon 含命令句式"你应该"）
const String kHardLimitFailJson = '''{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "character_agency",
      "dimension_name": "人物能动性",
      "phenomenon": "你应该主动选择",
      "evidence": ["第3段"],
      "reader_impact": "读者难以代入",
      "observation_visibility": "pronounced",
      "intent_alignment": "against"
    },
    {
      "dimension": "pacing_control",
      "dimension_name": "节奏",
      "phenomenon": "节奏偏快",
      "evidence": ["第5段"],
      "reader_impact": "情绪未铺垫",
      "observation_visibility": "moderate",
      "intent_alignment": "unclear"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话",
      "phenomenon": "对话密度高",
      "evidence": ["对话段"],
      "reader_impact": "信息过载",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "有潜力",
  "strengths": ["意象独特"]
}''';

/// 现象描述含「应该」（非命令句式）——K-10 误伤豁免夹具。
/// 三处 phenomenon 均为描述性情态词用法（「应该由…驱动」），
/// Editor 专用判定应放行；旧裸词判定会整条作废。
const String kDescriptiveShouldJson = '''{
  "possible_intent": "表达情绪",
  "intent_confidence": "moderate",
  "observations": [
    {
      "dimension": "character_agency",
      "dimension_name": "人物能动性",
      "phenomenon": "角色的选择应该由动机驱动",
      "evidence": ["第3段"],
      "reader_impact": "读者可感知行为逻辑",
      "observation_visibility": "pronounced",
      "intent_alignment": "against"
    },
    {
      "dimension": "pacing_control",
      "dimension_name": "节奏",
      "phenomenon": "信息密度应当集中在中段",
      "evidence": ["第5段"],
      "reader_impact": "读者关注度随之转移",
      "observation_visibility": "moderate",
      "intent_alignment": "unclear"
    },
    {
      "dimension": "dialogue_dynamics",
      "dimension_name": "对话",
      "phenomenon": "对话必须承担信息推进功能",
      "evidence": ["对话段"],
      "reader_impact": "信息传递效率高",
      "observation_visibility": "subtle",
      "intent_alignment": "aligned"
    }
  ],
  "overall_impression": "有潜力",
  "strengths": ["意象独特"]
}''';

/// 等待 captureError 的异步落库完成（内部 unawaited 写库，需轮询）。
Future<List<ErrorLogEntry>> waitForLogs(
  ErrorLogRepository repo,
  int minCount,
) async {
  for (var i = 0; i < 50; i++) {
    final logs = await repo.queryErrorLogs();
    if (logs.length >= minCount) return logs;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return repo.queryErrorLogs();
}

void main() {
  late AppDatabase db;
  late ErrorLogRepository errorLogRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    errorLogRepo = ErrorLogRepository(db);
    ErrorHandler.instance.resetForTesting();
    ErrorHandler.instance.attachRepository(errorLogRepo);
  });

  tearDown(() async {
    ErrorHandler.instance.resetForTesting();
    await db.close();
  });

  group('callEditorStream', () {
    test('#1 成功：display + [YS_EDITOR] JSON', () async {
      final raw = '这是给用户的反馈。\n[YS_EDITOR]\n$kValidEditorJson\n[/YS_EDITOR]';
      final llm = FakeLlmClient(raw);

      final deltas = <String>[];
      final result = await callEditorStream(llm, '测试文本', (d) => deltas.add(d));

      expect(result.observation, isNotNull);
      expect(result.observation!.possibleIntent, '表达情绪');
      expect(result.observation!.observations.length, 3);
      // displayContent 应包含标记前的文本
      expect(result.displayContent, contains('这是给用户的反馈'));
      // ADR-C88 非流式：onStream 不再回调（无增量）
      expect(deltas, isEmpty);
      // [YS_EDITOR] 块不进入展示内容
      expect(result.displayContent, isNot(contains('[YS_EDITOR]')));
      expect(result.displayContent, isNot(contains('possible_intent')));
    });

    test('#2 无 [YS_EDITOR] 标记 → displayContent=原文，observation=null', () async {
      final raw = '纯文本回复，没有标记';
      final llm = FakeLlmClient(raw);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNull);
      expect(result.displayContent, '纯文本回复，没有标记');
    });

    test('#3 [YS_EDITOR] 缺结束标记 → 抢救解析 + truncated=true（P1-1）', () async {
      // ADR-C88 观测增强（P1-1）：有头无尾不再直接判死，截取到末尾再解析。
      // 本例 JSON 本身完整（只是丢了 [/YS_EDITOR]），故 observation 抢救成功，
      // 但内容完整性不可确认 → 标 truncated=true 供上层上报。
      final raw = '反馈内容\n[YS_EDITOR]\n$kValidEditorJson';
      final llm = FakeLlmClient(raw);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNotNull);
      expect(result.truncated, isTrue);
      expect(result.displayContent, contains('反馈内容'));
    });

    test('#4 schema 校验失败（observations < 3）→ observation=null', () async {
      final raw = '[YS_EDITOR]\n$kSchemaFailJson\n[/YS_EDITOR]';
      final llm = FakeLlmClient(raw);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNull);
    });

    test('#5 硬限制失败（命令句式"你应该主动选择"）→ observation=null', () async {
      final raw = '[YS_EDITOR]\n$kHardLimitFailJson\n[/YS_EDITOR]';
      final llm = FakeLlmClient(raw);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNull);
    });

    test('#5b 现象描述含"应该"（非命令句式）→ 不再误伤（K-10 快速观察修复）', () async {
      // 根因（ADR-C89 后仍高频）：硬限制按裸词「应该」拦截，而现象描述
      // 天然使用情态词（「选择应该由动机驱动」是描述非命令）——真机
      // error_logs 实证 stage=validation + violations:[phenomenon:应该]。
      // Editor 专用判定只拦命令句式，此条应放行。
      final raw = '[YS_EDITOR]\n$kDescriptiveShouldJson\n[/YS_EDITOR]';
      final llm = FakeLlmClient(raw);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNotNull, reason: '现象描述含「应该」应放行，不得整条作废');
    });

    test('#6 LLM 抛异常 → 兜底文案，observation=null', () async {
      final llm = FakeLlmClient('', error: Exception('网络错误'));

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNull);
      expect(result.displayContent, '审稿通过，但生成编辑观察失败，请稍后重试');
    });

    test('#7 用户取消（DioExceptionType.cancel）→ 原样上抛，不写兜底文案', () async {
      // ADR-C88：取消不得被 catch (_) 吞成「审稿通过…失败」误导文案，
      // 必须原样上抛让调用方优雅复位。
      final llm = FakeLlmClient(
        '',
        error: DioException(
          requestOptions: RequestOptions(path: '/chat/completions'),
          type: DioExceptionType.cancel,
        ),
      );

      expect(
        () => callEditorStream(llm, '测试文本', (_) {}),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
    });
    test('#8 extraSystemMessages → 追加到 system 消息（默认不影响既有调用）', () async {
      final raw = '反馈\n[YS_EDITOR]\n$kValidEditorJson\n[/YS_EDITOR]';
      final llm = RecordingLlmClient(raw);

      final extra = ChatMessage(role: 'system', content: '轻量约束消息');
      final result = await callEditorStream(
        llm,
        '测试文本',
        (_) {},
        extraSystemMessages: [extra],
      );

      expect(result.observation, isNotNull);
      final systemContents = llm.capturedMessages
          .where((m) => m.role == 'system')
          .map((m) => m.content)
          .toList();
      // skill + extra，共 2 条 system
      expect(systemContents.length, 2);
      expect(systemContents.last, '轻量约束消息');
    });
  });

  group('ADR-C88 观测增强：失败留痕与截断检测', () {
    test('#9 F1 API 失败 → error_logs stage=api（原静默）', () async {
      final llm = FakeLlmClient('', error: Exception('网络错误'));

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.displayContent, '审稿通过，但生成编辑观察失败，请稍后重试');
      final logs = await waitForLogs(errorLogRepo, 1);
      expect(logs.length, 1);
      expect(logs.last.context?['stage'], 'api');
      expect(logs.last.context?['reason'], 'unexpected_error');
      expect(logs.last.context?['error'], contains('网络错误'));
    });

    test('#10 F2 取不出 observation → stage=parse + 结构化归因（无内容泄露）', () async {
      final raw = '[YS_EDITOR]\n{"bad": json}\n[/YS_EDITOR]';

      await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      final logs = await waitForLogs(errorLogRepo, 1);
      expect(logs.last.context?['stage'], 'parse');
      expect(logs.last.context?['reason'], 'json_invalid');
      expect(logs.last.context?['contentLength'], raw.length);
      // D11：日志上下文不再承载用户可读内容（前 160 字符已移除，截断判定由 truncated 承担）
      expect(logs.last.context?.containsKey('head160'), isFalse);
    });

    test('#11 F4 硬限制拦截 → stage=hardlimit + violations', () async {
      final raw = '[YS_EDITOR]\n$kHardLimitFailJson\n[/YS_EDITOR]';

      await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      final logs = await waitForLogs(errorLogRepo, 1);
      expect(logs.last.context?['stage'], 'hardlimit');
      expect(logs.last.context?['reason'], 'verdict_words');
      expect(logs.last.category, 'validation');
      final violations = logs.last.context?['violations'] as List<dynamic>;
      expect(violations.first, contains('character_agency.phenomenon'));
    });

    test('#12 F3 用户取消 → 不落 error_logs（预期行为不污染）', () async {
      final llm = FakeLlmClient(
        '',
        error: DioException(
          requestOptions: RequestOptions(path: '/chat/completions'),
          type: DioExceptionType.cancel,
        ),
      );

      await expectLater(
        () => callEditorStream(llm, '测试文本', (_) {}),
        throwsA(isA<DioException>()),
      );
      // 留一点时间：若误接留痕，此处的轮询能抓到
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await errorLogRepo.queryErrorLogs(), isEmpty);
    });

    test('#13 截断（finish_reason=length + 缺结束标记）→ 与「没生成」区分', () async {
      // 尾部被 max_tokens 截断：JSON 缺右半段，抢救失败，但 truncated=true
      // 使 error_logs 能明确归因为「内容被截断」而非「模型没输出」。
      final cut = kValidEditorJson.substring(0, kValidEditorJson.length - 40);
      final llm = FakeLlmClient('[YS_EDITOR]\n$cut', finishReason: 'length');

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNull);
      expect(result.truncated, isTrue);
      final logs = await waitForLogs(errorLogRepo, 1);
      expect(logs.last.context?['stage'], 'parse');
      expect(logs.last.context?['truncated'], true);
      expect(logs.last.context?['finishReason'], 'length');
    });

    test('#14 缺结束标记但 JSON 完整 → 抢救成功 + 标 truncated_recovered', () async {
      final llm = FakeLlmClient('[YS_EDITOR]\n$kValidEditorJson');

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(result.observation, isNotNull);
      expect(result.truncated, isTrue);
      final logs = await waitForLogs(errorLogRepo, 1);
      expect(logs.last.context?['reason'], 'truncated_recovered');
    });
  });

  // T-20261218-04：无 [YS_EDITOR] 标记但正文含可校验观察 JSON 时的解析层兜底。
  // 成功：剥掉 JSON 块（含 fence），剩余正文保留；失败：分型仍 no_marker，
  // displayContent 保持原文，不伪造观察。硬限制校验仍走 service 原路径。
  group('解析兜底：无 [YS_EDITOR] 标记（T-20261218-04）', () {
    test('#15 fence 合法 JSON → 抢救成功，剥掉 JSON 块保留前文', () async {
      final raw = '这是给用户的观察反馈。\n```json\n$kValidEditorJson\n```';
      final result = await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      expect(result.observation, isNotNull);
      expect(result.observation!.observations.length, 3);
      expect(result.failureReason, isNull);
      expect(result.truncated, isFalse);
      expect(result.displayContent, contains('这是给用户的观察反馈'));
      expect(result.displayContent, isNot(contains('possible_intent')));
      expect(result.displayContent, isNot(contains('```')));
    });

    test('#16 裸合法 JSON 且无剩余正文 → displayContent 为空串', () async {
      final result = await callEditorStream(
        FakeLlmClient(kValidEditorJson),
        '测试文本',
        (_) {},
      );

      expect(result.observation, isNotNull);
      expect(result.failureReason, isNull);
      expect(result.displayContent, '');
    });

    test('#17 裸合法 JSON 带前后文 → 剥掉 JSON，保留前后文', () async {
      final raw = '前置说明。\n$kValidEditorJson\n结尾补充。';
      final result = await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      expect(result.observation, isNotNull);
      expect(result.failureReason, isNull);
      expect(result.displayContent, contains('前置说明'));
      expect(result.displayContent, contains('结尾补充'));
      expect(result.displayContent, isNot(contains('possible_intent')));
    });

    test('#18 纯文本 → no_marker，displayContent 保持原文', () async {
      const raw = '纯文本回复，没有任何标记或 JSON';
      final result = await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      expect(result.observation, isNull);
      expect(result.failureReason, 'no_marker');
      expect(result.displayContent, raw);
    });

    test('#19 畸形 JSON → no_marker，displayContent 保持原文', () async {
      const raw = '先说几句。\n{"bad": json 畸形}\n说完了。';
      final result = await callEditorStream(FakeLlmClient(raw), '测试文本', (_) {});

      expect(result.observation, isNull);
      expect(result.failureReason, 'no_marker');
      expect(result.displayContent, raw);
    });

    test(
      '#20 schema 不合（observations < 3）→ no_marker，displayContent 保持原文',
      () async {
        final raw = '观察记录。\n$kSchemaFailJson';
        final result = await callEditorStream(
          FakeLlmClient(raw),
          '测试文本',
          (_) {},
        );

        expect(result.observation, isNull);
        expect(result.failureReason, 'no_marker');
        expect(result.displayContent, raw);
      },
    );
  });

  // T-20261218-07 AC-4：首发空内容/截断 → 关思考兜底重发恰一次；无循环、无第三次。
  group('AC-4 空内容/截断关思考兜底重发（T-20261218-07）', () {
    test(
      '#21 首发空内容 + finish=length → 共 2 次，第 2 次 thinking disabled + 兜底预算',
      () async {
        final first = ChatCompletionResult(content: '', finishReason: 'length');
        final second = ChatCompletionResult(
          content: '反馈\n[YS_EDITOR]\n$kValidEditorJson\n[/YS_EDITOR]',
          finishReason: 'stop',
        );
        final llm = RecordingFallbackLlm([first, second]);

        final result = await callEditorStream(llm, '测试文本', (_) {});

        expect(llm.calls.length, 2, reason: '兜底只重发恰一次，不得循环或出现第三次');
        expect(result.observation, isNotNull);
        // 第 1 次：沿用默认档位，不带兜底 extraBody。
        expect(llm.calls[0].extraBody, isNull);
        // 第 2 次：关思考 + 兜底预算。
        expect(
          llm.calls[1].maxTokens,
          LlmConfig.chunkAnalysisFallbackMaxTokens,
        );
        expect(
          llm.calls[1].extraBody,
          LlmConfig.chunkAnalysisFallbackExtraBody,
        );
        final thinking =
            llm.calls[1].extraBody?['thinking'] as Map<String, dynamic>?;
        expect(thinking?['type'], 'disabled');
      },
    );

    test('#22 两次都空 → 共 2 次、无第 3 次，issue 按既有分型', () async {
      final first = ChatCompletionResult(content: '', finishReason: 'length');
      final second = ChatCompletionResult(content: '', finishReason: 'length');
      final llm = RecordingFallbackLlm([first, second]);

      final result = await callEditorStream(llm, '测试文本', (_) {});

      expect(llm.calls.length, 2, reason: '不得出现第 3 次请求');
      expect(result.observation, isNull);
      // 既有分型：正文空白走 parser no_marker；finish=length 仍标 truncated。
      expect(result.failureReason, 'no_marker');
      expect(result.truncated, isTrue);
    });

    test('#23 AC-5 整章观察预算回退 8192', () {
      expect(LlmConfig.editorEntryObservationMaxTokens, 8192);
      expect(LlmConfig.editorObservationMaxTokens, 8192);
    });
  });
}
