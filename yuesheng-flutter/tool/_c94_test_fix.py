# -*- coding: utf-8 -*-
"""从 HEAD 恢复 fallback 测试文件并精确重写（一次性脚本，改坏文件后的修复）。"""
import subprocess

p = r"D:\ai-teacher\yuesheng-flutter\test\services\llm_client_stream_fallback_test.dart"
rel = "yuesheng-flutter/test/services/llm_client_stream_fallback_test.dart"

raw = subprocess.run(
    ["git", "-C", r"D:\ai-teacher", "show", "HEAD:" + rel],
    capture_output=True, encoding="utf-8", errors="replace",
).stdout
d = raw

# 1. 头部覆盖清单补第 7 条
old_head = """//   6. caller extraBody 合并：保留键剥离 + 兜底参数优先级（尝试 2 胜出）
// ─────────────────────────────────────────────────────────────"""
new_head = """//   6. caller extraBody 合并：保留键剥离 + 兜底参数优先级（尝试 2 胜出）
//   7. A-1b 五②：空流尝试端点不回 usage 帧 ⇒ 补零 token 埋点
//      （purpose=streamEmptyFallback，每次空流尝试各一条；半输出 /
//      非 deepseek 不降级 ⇒ 无该埋点）
// ─────────────────────────────────────────────────────────────"""
assert d.count(old_head) == 1, "head=%d" % d.count(old_head)
d = d.replace(old_head, new_head)

# 2. import llm_usage + llm_concurrency_gate
old_imp = "import 'package:writingcoach/services/llm_config_storage.dart';"
new_imp = (
    "import 'package:writingcoach/services/llm_config_storage.dart';\n"
    "import 'package:writingcoach/services/llm_concurrency_gate.dart';\n"
    "import 'package:writingcoach/services/llm_usage.dart';"
)
assert d.count(old_imp) == 1, "imp=%d" % d.count(old_imp)
d = d.replace(old_imp, new_imp)

# 3. _client 加可选 sink
old_client = """LlmClient _client(_SseScriptAdapter adapter, String model) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_secureChannel, (call) async {
    final key = (call.arguments as Map?)?['key'] as String?;
    final store = <String, String>{
      'yuesheng_api_key': 'k0',
      'yuesheng_api_base_url': 'https://main/v1',
      'yuesheng_api_model': model,
    };
    return store[key];
  });
  // 网络预检（checkNetwork）platform channel mock：Wi-Fi 在线
  messenger.setMockMethodCallHandler(_connChannel, (call) async {
    if (call.method == 'check') return <String>['wifi'];
    return null;
  });
  return LlmClient(
    LlmConfigStorage(const FlutterSecureStorage()),
    Dio()..httpClientAdapter = adapter,
  );
}"""
new_client = """LlmClient _client(
  _SseScriptAdapter adapter,
  String model, {
  LlmUsageSink? sink,
}) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_secureChannel, (call) async {
    final key = (call.arguments as Map?)?['key'] as String?;
    final store = <String, String>{
      'yuesheng_api_key': 'k0',
      'yuesheng_api_base_url': 'https://main/v1',
      'yuesheng_api_model': model,
    };
    return store[key];
  });
  // 网络预检（checkNetwork）platform channel mock：Wi-Fi 在线
  messenger.setMockMethodCallHandler(_connChannel, (call) async {
    if (call.method == 'check') return <String>['wifi'];
    return null;
  });
  return LlmClient(
    LlmConfigStorage(const FlutterSecureStorage()),
    Dio()..httpClientAdapter = adapter,
    null,
    null,
    LlmConcurrencyGate(),
    sink,
  );
}"""
assert d.count(old_client) == 1, "client=%d" % d.count(old_client)
d = d.replace(old_client, new_client)

# 4. _Sink 类插在 _Collector 前
old_coll = "/// 回调采集器：分帧记录 content token 与 isDone 投递次数。\nclass _Collector {"
new_coll = """/// 采集器：记录 (kind, usage) 序列（A-1b 五② 埋点断言用）。
class _Sink {
  final List<(LlmUsageKind, LlmUsage)> received = [];

  void call(LlmUsage usage, LlmUsageKind kind) {
    received.add((kind, usage));
  }
}

/// 回调采集器：分帧记录 content token 与 isDone 投递次数。
class _Collector {"""
assert d.count(old_coll) == 1, "coll=%d" % d.count(old_coll)
d = d.replace(old_coll, new_coll)

# 5. 新 group 插到 main 末尾闭合前（最后出现的一行 "  });\n}" 之前的 "  });"）
new_group = """
  group('A-1b 五②：C94 空流尝试补零 token 埋点', () {
    test('deepseek 双空流 → sink 收到 2 条 streamEmptyFallback（零 token）',
        () async {
      final adapter = _SseScriptAdapter([
        _sse(_kPureReasoningStream),
        _sse(_kPureReasoningStream),
      ]);
      final sink = _Sink();
      final collector = _Collector();
      await _client(adapter, 'deepseek-reasoner', sink: sink.call).streamChat(
        const [ChatMessage(role: 'user', content: 'hi')],
        collector.call,
      );
      expect(adapter.requestBodies, hasLength(2));
      expect(sink.received, hasLength(2),
          reason: '两次空流尝试各补一条埋点');
      for (final (kind, usage) in sink.received) {
        expect(kind, LlmUsageKind.stream);
        expect(usage.context?.purpose, LlmCallPurpose.streamEmptyFallback);
        expect(usage.promptTokens, 0);
        expect(usage.completionTokens, 0);
        expect(usage.reasoningTokens, 0);
      }
    });

    test('尝试 2 救回（有内容）→ 仅尝试 1 一条 streamEmptyFallback', () async {
      final adapter = _SseScriptAdapter([
        _sse(_kPureReasoningStream),
        _sse(_kContentStream),
      ]);
      final sink = _Sink();
      final collector = _Collector();
      await _client(adapter, 'deepseek-v4-flash', sink: sink.call).streamChat(
        const [ChatMessage(role: 'user', content: 'hi')],
        collector.call,
      );
      expect(adapter.requestBodies, hasLength(2));
      expect(sink.received, hasLength(1),
          reason: '尝试 2 有 content ⇒ 走正常流式埋点路径，不再补零 token');
      expect(sink.received.single.$2.context?.purpose,
          LlmCallPurpose.streamEmptyFallback);
    });

    test('半输出不降级 → 无 streamEmptyFallback 埋点', () async {
      final adapter = _SseScriptAdapter([_sse(_kContentStream)]);
      final sink = _Sink();
      final collector = _Collector();
      await _client(adapter, 'deepseek-v4-flash', sink: sink.call).streamChat(
        const [ChatMessage(role: 'user', content: 'hi')],
        collector.call,
      );
      expect(adapter.requestBodies, hasLength(1));
      expect(sink.received, isEmpty);
    });

    test('非 deepseek 空流不降级 → 无 streamEmptyFallback 埋点', () async {
      final adapter = _SseScriptAdapter([_sse(_kPureReasoningStream)]);
      final sink = _Sink();
      final collector = _Collector();
      await _client(adapter, 'some-generic-model', sink: sink.call).streamChat(
        const [ChatMessage(role: 'user', content: 'hi')],
        collector.call,
      );
      expect(adapter.requestBodies, hasLength(1));
      expect(sink.received, isEmpty);
    });
  });
"""
# 文件末尾 = main 闭合 "}"。其前一行是 "  });"（最后一个 group 的闭合）。
assert d.rstrip().endswith("}"), "tail"
# 找最后一次 "  });\n}" 前的插入点
idx = d.rfind("  });\n}")
assert idx > 0, "no tail anchor"
d = d[:idx] + "  });" + new_group + "}" + d[idx + len("  });\n}"):]

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK rewrite, lines=%d" % len(d.splitlines()))
