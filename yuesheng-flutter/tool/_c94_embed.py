# -*- coding: utf-8 -*-
"""llm_client.dart: C94 空流分支补 llm_call 埋点。"""
import io

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\llm_client.dart"
d = open(p, encoding="utf-8").read()

old = """    debugPrint(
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
    debugPrint(
      second.emitted
          ? '[ADR-C94] 兜底尝试 2 救回（有内容输出）model=${c.model}'
          : '[ADR-C94] 兜底尝试 2 仍空，正常返回交上层防线 model=${c.model}',
    );
    return _flushIsDone(callback, isDoneSeen);
  }"""

new = """    // A-1b 五②：尝试 1 零 content 且端点未回 usage 帧 ⇒ 正常流式埋点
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

assert d.count(old) == 1, "anchor count=%d" % d.count(old)
d = d.replace(old, new)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK c94 branch")
