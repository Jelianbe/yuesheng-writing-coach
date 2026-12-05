# -*- coding: utf-8 -*-
"""llm_client.dart: _streamAttemptLoop 抽 C94 兜底 helper（R-019 回落 ≤50）。"""
p = r"D:\ai-teacher\yuesheng-flutter\lib\services\llm_client.dart"
d = open(p, encoding="utf-8").read()

old = """    // 判据见上方 doc：半输出不降级；零 content token 一律可降级（无论 [DONE]）。
    if (first.emitted) return _flushIsDone(callback, isDoneSeen);
    final profile = classifyLlmModel(c.model);
    if (!profile.fallbackDisableThinking) {
      return _flushIsDone(callback, isDoneSeen);
    }
    // A-1b 五②：尝试 1 零 content 且端点未回 usage 帧 ⇒ 正常流式埋点
    // 不可达，llm_call 口径会漏记该次调用。此处补零 token 埋点（旁路，
    // 不阻断主流程）。
    _reportEmptyStreamAttempt(c.model);
    debugPrint(
      '[ADR-C94] streamChat 空流（零 content token，收尾 done=${first.done}）'
      '→ deepseek 系兜底重试 model=${c.model}（尝试 2 注入 thinking disabled）',
    );
    final second = await _runStreamAttempt(
      c,
      messages,
      bufferedCallback,
      cancelToken,
      extraBody: _fallbackExtraBody(extraBody),
    );
    if (!second.emitted) {
      // 尝试 2 仍空：同样无 usage 帧，对称补埋点。
      _reportEmptyStreamAttempt(c.model);
    }
    debugPrint(
      second.emitted
          ? '[ADR-C94] 兜底尝试 2 救回（有内容输出）model=${c.model}'
          : '[ADR-C94] 兜底尝试 2 仍空，正常返回交上层防线 model=${c.model}',
    );
    return _flushIsDone(callback, isDoneSeen);
  }"""

new = """    // 判据见上方 doc：半输出不降级；零 content token 一律可降级（无论 [DONE]）。
    if (first.emitted) return _flushIsDone(callback, isDoneSeen);
    final profile = classifyLlmModel(c.model);
    if (!profile.fallbackDisableThinking) {
      return _flushIsDone(callback, isDoneSeen);
    }
    // ADR-C94：deepseek 系空流 → 尝试 2 注入 thinking disabled 兜底重试
    // （含 A-1b 五② 空流埋点，R-019 拆出）。
    await _runC94Fallback(
      c,
      messages,
      bufferedCallback,
      cancelToken,
      extraBody: extraBody,
    );
    return _flushIsDone(callback, isDoneSeen);
  }

  /// ADR-C94 兜底尝试 2（R-019 拆出）：deepseek 系空流降级重试。
  ///
  /// 语义同 [_streamAttemptLoop] doc：零 content token 一律可降级；尝试 2
  /// 注入 [LlmConfig.teachingStreamFallbackExtraBody]（合并参数见
  /// [_fallbackExtraBody]）。A-1b 五②：空流尝试端点不回 usage 帧 ⇒
  /// 正常流式埋点不可达，每次空流尝试补一条零 token 埋点（旁路）。
  Future<void> _runC94Fallback(
    LlmConfigValues c,
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback,
    CancelToken? cancelToken, {
    required Map<String, dynamic>? extraBody,
  }) async {
    _reportEmptyStreamAttempt(c.model);
    debugPrint(
      '[ADR-C94] streamChat 空流（零 content token）'
      '→ deepseek 系兜底重试 model=${c.model}（尝试 2 注入 thinking disabled）',
    );
    final second = await _runStreamAttempt(
      c,
      messages,
      callback,
      cancelToken,
      extraBody: _fallbackExtraBody(extraBody),
    );
    if (!second.emitted) {
      // 尝试 2 仍空：同样无 usage 帧，对称补埋点。
      _reportEmptyStreamAttempt(c.model);
    }
    debugPrint(
      second.emitted
          ? '[ADR-C94] 兜底尝试 2 救回（有内容输出）model=${c.model}'
          : '[ADR-C94] 兜底尝试 2 仍空，正常返回交上层防线 model=${c.model}',
    );
  }"""

assert d.count(old) == 1, "anchor=%d" % d.count(old)
d = d.replace(old, new)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK split")
