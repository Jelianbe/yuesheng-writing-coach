// ─────────────────────────────────────────────────────────────
// Editor Service
// 复刻 yuesheng-android/src/services/editor-service.ts
//
// 用 chatCompletionWithMeta（非流式，ADR-C88）调 editor-observation skill，
// 一次性拿完整响应，parseEditorObservation + validateEditorOutput 完整校验，
// 拦截 [YS_EDITOR] 块（不转发给用户）。
//
// 失败处理（不 throw，取消除外）：
//   - API 错误 → 兜底文案 displayContent，observation = null
//   - 解析失败 → 去标记原文 displayContent，observation = null
//   - 校验失败 → 同解析失败
//   - 用户取消（DioExceptionType.cancel）→ 原样上抛（调用方优雅复位）
//
// 失败留痕（ADR-C88 观测增强）：除用户取消外的失败路径统一经
// _logObserveFailure 落 error_logs，带 stage（api/parse/hardlimit）+
// contentLength + truncated（前 160 字符已移除：不承载用户可读内容，truncated 标记已足以判断是否截断），真机失败可直接归因、不再靠猜。
// ─────────────────────────────────────────────────────────────

import 'package:dio/dio.dart';
import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/config/svc_copy.dart';
import 'package:writingcoach/services/agent_skills.dart';
import 'package:writingcoach/services/editor_parser.dart';
import 'package:writingcoach/services/editor_validator.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/input_integrity.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/services/llm_usage.dart';

/// 失败阶段（error_logs.context.stage）
const String _stageApi = 'api';
const String _stageParse = 'parse';
const String _stageHardLimit = 'hardlimit';

class EditorStreamResult {
  final String displayContent;
  final EditorResult? observation;

  /// 响应不完整（finish_reason='length' 或缺 [/YS_EDITOR]）→ true。
  ///
  /// 即便 observation 非空也只代表抢救出了一部分，调用方据此给
  /// 「内容被截断」文案，与「未生成有效结果」区分开。
  final bool truncated;

  /// 未取出 observation 的失败原因（成功为 null）：
  /// `no_marker` / `truncated` / `json_invalid` / `schema_invalid` /
  /// `api_error` / `unexpected_error`。供上层做失败分型可见化。
  final String? failureReason;

  const EditorStreamResult({
    required this.displayContent,
    this.observation,
    this.truncated = false,
    this.failureReason,
  });
}

/// 调用 Editor Agent 对文本做叙事层编辑观察。
///
/// 真源：editor-service.ts callEditorStream
///
/// [onStream] 收到的是去除 [YS_EDITOR] 块的自然语言部分。
/// [extraSystemMessages]（批次68 A7）：轻通道可附加额外 system 约束
///（如轻量观察表达密度约束），默认空不影响既有调用。
/// [maxTokens] 可选预算上限；null ⇒ 沿用 [LlmConfig.editorObservationMaxTokens]
///（实时轻通道 8192）。诊断入口整章观察传
/// [LlmConfig.editorEntryObservationMaxTokens]（8192；空内容/截断由关思考重发兜底）。
Future<EditorStreamResult> callEditorStream(
  LlmClient llmClient,
  String text,
  void Function(String delta) onStream, {
  CancelToken? cancelToken,
  List<ChatMessage> extraSystemMessages = const [],
  int? maxTokens,
}) async {
  // onStream 不再回调（签名保留兼容既有调用方）。
  try {
    return await _observeWithFallback(
      llmClient,
      text,
      cancelToken: cancelToken,
      extraSystemMessages: extraSystemMessages,
      maxTokens: maxTokens,
    );
  } on DioException catch (e) {
    if (e.type == DioExceptionType.cancel) rethrow; // 用户取消向上传播
    // F1：API/网络错误（原静默，仅一句兜底文案，error_logs 为零）
    _logObserveFailure(stage: _stageApi, reason: 'api_error', error: e);
    return const EditorStreamResult(
      displayContent: kEditorObservationFailed,
      observation: null,
      failureReason: 'api_error',
    );
  } catch (e, stack) {
    // F1：其他异常（配置缺失/网络不可用/JSON 解码等）同样留痕，不抛出
    _logObserveFailure(
      stage: _stageApi,
      reason: 'unexpected_error',
      error: e,
      stack: stack,
    );
    return const EditorStreamResult(
      displayContent: kEditorObservationFailed,
      observation: null,
      failureReason: 'unexpected_error',
    );
  }
}

/// 发观察请求；首发空内容/截断 → 关思考兜底重发恰一次（无循环、无第三次请求）。
Future<EditorStreamResult> _observeWithFallback(
  LlmClient llmClient,
  String text, {
  CancelToken? cancelToken,
  List<ChatMessage> extraSystemMessages = const [],
  int? maxTokens,
}) async {
  var completion = await _requestEditorCompletion(
    llmClient,
    text,
    cancelToken: cancelToken,
    extraSystemMessages: extraSystemMessages,
    maxTokens: maxTokens,
  );
  var result = _finalizeEditorResult(completion);
  if (_needsFallback(result, completion)) {
    completion = await _requestEditorCompletion(
      llmClient,
      text,
      cancelToken: cancelToken,
      extraSystemMessages: extraSystemMessages,
      maxTokens: LlmConfig.chunkAnalysisFallbackMaxTokens,
      extraBody: LlmConfig.chunkAnalysisFallbackExtraBody,
    );
    result = _finalizeEditorResult(completion);
  }
  return result;
}

/// 发 Editor 观察请求（R-019 拆出：callEditorStream ≤50 行）。
Future<ChatCompletionResult> _requestEditorCompletion(
  LlmClient llmClient,
  String text, {
  CancelToken? cancelToken,
  List<ChatMessage> extraSystemMessages = const [],
  int? maxTokens,
  Map<String, dynamic>? extraBody,
}) async {
  // C13：标注写作实时观察链路（在 chatCompletionWithContinuation 入口消费）。
  llmClient.markCallContext(
    const LlmCallContext(purpose: LlmCallPurpose.editorObservation),
  );
  final messages = _buildEditorMessages(text, extraSystemMessages);
  // 源面最小只读通路（2026-12-11）：观察链也要一条「正文有没有整段进 prompt」
  // 的读数。只打日志，不阻断、不改返回值。
  reportInputIntegrity(
    stage: 'observation',
    chapterText: text,
    outgoingText: messages.last.content,
  );
  return llmClient.chatCompletionWithContinuation(
    messages,
    cancelToken: cancelToken,
    maxTokens: maxTokens ?? LlmConfig.editorObservationMaxTokens,
    extraBody: extraBody,
    retryPolicy: LlmRetryPolicy(
      maxAttempts: LlmConfig.editorObservationMaxAttempts,
    ),
  );
}

/// AC-4 兜底判据：首发取不出 observation，且正文空白或被截断（finish=length）。
/// 命中才允许关思考重发恰一次；非空正文的解析失败（如纯文本 no_marker）不重发。
bool _needsFallback(
  EditorStreamResult result,
  ChatCompletionResult completion,
) {
  if (result.observation != null) return false;
  return completion.content.trim().isEmpty || completion.isTruncated;
}

/// 构建编辑观察请求消息（R-019 拆出：callEditorStream）。
List<ChatMessage> _buildEditorMessages(
  String text,
  List<ChatMessage> extraSystemMessages,
) {
  final userPrompt = '请对以下小说文本做编辑观察。\n\n## 待观察文本\n\n$text';
  return <ChatMessage>[
    ChatMessage(role: 'system', content: kEditorObservationSkillContent),
    ...extraSystemMessages,
    ChatMessage(role: 'user', content: userPrompt),
  ];
}

/// 收尾：解析 + 硬限制校验 + 组装结果（R-019 职责级拆分：
/// 「观察缺失」与「硬限制拦截/抢救成功」两段各自成方法）。
EditorStreamResult _finalizeEditorResult(ChatCompletionResult completion) {
  final raw = completion.content;
  final parsed = parseEditorObservation(raw);
  // 截断的两个信号任一命中即视为内容不完整：端点报 finish_reason='length'，
  // 或响应缺 [/YS_EDITOR] 结束标记（parser 已尝试截取到末尾抢救）。
  final truncated = parsed.truncated || completion.isTruncated;
  final observation = parsed.observation;

  if (observation == null) {
    return _assembleParseFailure(
      completion: completion,
      raw: raw,
      parsed: parsed,
      truncated: truncated,
    );
  }
  return _assembleValidObservation(
    completion: completion,
    raw: raw,
    parsed: parsed,
    observation: observation,
    truncated: truncated,
  );
}

/// 观察缺失段：取不出 observation（无标记/截断/JSON 畸形/schema 不合），
/// 留痕后组装「无观察」结果。
EditorStreamResult _assembleParseFailure({
  required ChatCompletionResult completion,
  required String raw,
  required EditorParseResult parsed,
  required bool truncated,
}) {
  _logParseFailure(
    finishReason: completion.finishReason,
    raw: raw,
    truncated: truncated,
    failureReason: parsed.failureReason,
  );
  return EditorStreamResult(
    displayContent: parsed.displayContent,
    truncated: truncated,
    failureReason: parsed.failureReason,
  );
}

/// 观察有效段：硬限制校验 → 拦截则组装拦截结果；抢救成功则留痕并组装结果。
EditorStreamResult _assembleValidObservation({
  required ChatCompletionResult completion,
  required String raw,
  required EditorParseResult parsed,
  required EditorResult observation,
  required bool truncated,
}) {
  // parser 已做 schema 校验，service 只做硬限制校验
  final hardLimit = checkHardLimits(observation);
  if (!hardLimit.passed) {
    // F4：判决词拦截（原无任何文案、无任何留痕）
    _logHardLimitFailure(raw, truncated, hardLimit);
    return EditorStreamResult(
      displayContent: parsed.displayContent,
      truncated: truncated,
    );
  }
  if (truncated) {
    // 截断但抢救成功：内容可能不完整，留痕供阈值校准（observation 仍可用）
    _logObserveFailure(
      stage: _stageParse,
      reason: 'truncated_recovered',
      content: raw,
      truncated: true,
      finishReason: completion.finishReason,
    );
  }
  return EditorStreamResult(
    displayContent: parsed.displayContent,
    observation: observation,
    truncated: truncated,
  );
}

/// 取不出 observation 的留痕（R-019 拆出：_finalizeEditorResult）。
void _logParseFailure({
  required String raw,
  required bool truncated,
  required String? failureReason,
  String? finishReason,
}) {
  _logObserveFailure(
    stage: _stageParse,
    reason: failureReason ?? 'unknown',
    content: raw,
    truncated: truncated,
    finishReason: finishReason,
  );
}

/// 硬限制（判决词）拦截的留痕（R-019 拆出：_finalizeEditorResult）。
void _logHardLimitFailure(
  String raw,
  bool truncated,
  HardLimitResult hardLimit,
) {
  _logObserveFailure(
    stage: _stageHardLimit,
    reason: 'verdict_words',
    content: raw,
    truncated: truncated,
    category: 'validation',
    extra: {
      'violations': hardLimit.violations
          .map((v) => '${v.dimension}.${v.field}:${v.verdictWords.join('/')}')
          .toList(),
    },
  );
}

/// 快速观察失败统一留痕（ADR-C88 观测增强）。
///
/// [stage] api/parse/hardlimit；[reason] 具体原因（api_error / no_marker /
/// truncated / json_invalid / schema_invalid / verdict_words …）；
/// [content] 原始响应（只取长度 + truncated 标记入 context；前 160 字符已移除，
/// 不承载用户可读内容，截断判定由 [truncated] 承担）。
/// 用户取消（F3）不调用本方法——取消是预期行为，记入会污染 error_logs。
void _logObserveFailure({
  required String stage,
  required String reason,
  String content = '',
  bool truncated = false,
  String level = 'warn',
  String category = 'api',
  String? finishReason,
  Object? error,
  StackTrace? stack,
  Map<String, dynamic>? extra,
}) {
  ErrorHandler.instance.captureError(
    level: level,
    category: category,
    message: '快速观察失败 stage=$stage reason=$reason',
    context: {
      'stage': stage,
      'reason': reason,
      'contentLength': content.length,
      'truncated': truncated,
      'finishReason': ?finishReason,
      'error': ?error?.toString(),
      ...?extra,
    },
    stack: stack?.toString(),
  );
}
