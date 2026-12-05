# -*- coding: utf-8 -*-
"""llm_client.dart: 插入 _reportEmptyStreamAttempt helper。"""
p = r"D:\ai-teacher\yuesheng-flutter\lib\services\llm_client.dart"
d = open(p, encoding="utf-8").read()

anchor = """    } catch (_) {
      // 观测失败静默：绝不影响请求结果
    }
  }

  /// 把响应体归一化为 JSON 对象（供 [_reportUsage] 取 `usage`）。"""

helper = """    } catch (_) {
      // 观测失败静默：绝不影响请求结果
    }
  }

  /// A-1b 五②：C94 空流尝试的**零 usage 埋点**（旁路，永不抛出）。
  ///
  /// 空流（零 content token 且收尾正常）时端点**不回落 usage 帧**，正常
  /// 流式埋点 [_reportUsage] 不可达 ⇒ llm_call 口径漏记该次调用。此处
  /// 构造零 token [LlmUsage] 补记：token 全 0 = 未知（不是真实用量），
  /// `purpose=streamEmptyFallback` 供审计侧计数；`reasoning_tokens=0`
  /// 与 A-1b 事后判据互证。任何异常静默吞掉，不得阻断主流程。
  void _reportEmptyStreamAttempt(String model) {
    try {
      final ctx = _activeCallContext;
      _usageSink(
        LlmUsage(
          promptTokens: 0,
          completionTokens: 0,
          cachedTokens: 0,
          reasoningTokens: 0,
          model: model,
          context: ctx == null
              ? const LlmCallContext(
                  purpose: LlmCallPurpose.streamEmptyFallback,
                )
              : LlmCallContext(
                  purpose: LlmCallPurpose.streamEmptyFallback,
                  sessionId: ctx.sessionId,
                ),
        ),
        LlmUsageKind.stream,
      );
    } catch (_) {
      // 观测失败静默：绝不影响请求结果
    }
  }

  /// 把响应体归一化为 JSON 对象（供 [_reportUsage] 取 `usage`）。"""

assert d.count(anchor) == 1, "anchor count=%d" % d.count(anchor)
d = d.replace(anchor, helper)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK helper")
