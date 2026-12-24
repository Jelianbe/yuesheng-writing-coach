// ─────────────────────────────────────────────────────────────
// T-20261224-19 关4 —— SSE 坏帧「不许静默」留痕
//
// 【修前形态】`llm_client._handleSseData` 对 `jsonDecode` 异常 `catch (_)` 直接忽略
//   （原 llm_client.dart:1059-1061）⇒ 服务端下发畸形 `data:` 帧时：
//   上游看到「零 content + 收到 [DONE]」= 空流 ⇒ 用户被告知「模型没返回内容」，
//   真因（坏帧）在所有证据里完全不存在。关4 只要求「不许静默、留痕可分辨」。
//
// 【本文件断言（行为，非实现）】
//   ① 坏帧流（2 帧畸形 + [DONE]，零 content）⇒ lastStreamHadBadFrames=true、
//      计数=2、首帧摘要非空；且 streamChat 不抛（解析失败仍是「这一帧不产 token」）。
//   ② 真·空流（只有 [DONE]）⇒ 计数=0（分得开，才叫可分辨）。
//   ③ 好坏混流（1 帧好 + 1 帧坏 + [DONE]）⇒ 正常内容照常投递、计数=1
//      （留痕不得改变正常输出）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_concurrency_gate.dart';
import 'package:writingcoach/services/llm_config_storage.dart';

const _secureChannel = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);
const _connChannel = MethodChannel('dev.fluttercommunity.plus/connectivity');

/// 按脚本返回 SSE 的 Dio adapter（单次尝试即消费完）。
class _SseScriptAdapter implements HttpClientAdapter {
  _SseScriptAdapter(this.script);
  final List<ResponseBody> script;
  int _cursor = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final item = script[_cursor < script.length ? _cursor : script.length - 1];
    _cursor++;
    return item;
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _sse(String raw) => ResponseBody(
  Stream.value(Uint8List.fromList(utf8.encode(raw))),
  200,
  headers: {
    'content-type': ['text/event-stream'],
  },
);

class _Collector {
  final List<String> tokens = [];
  int isDoneCount = 0;
  void call(LlmStreamResponse resp) {
    if (resp.isDone) {
      isDoneCount++;
    } else if (resp.content.isNotEmpty) {
      tokens.add(resp.content);
    }
  }
}

LlmClient _client(_SseScriptAdapter adapter, String model) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_secureChannel, (call) async {
    final key = (call.arguments as Map?)?['key'] as String?;
    const store = <String, String>{
      'yuesheng_api_key': 'k0',
      'yuesheng_api_base_url': 'https://main/v1',
    };
    if (key == 'yuesheng_api_model') return model;
    return store[key];
  });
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
    null,
  );
}

/// 两帧畸形 JSON（`data:` 前缀齐全，确保真的进了解码器）+ [DONE]，零 content。
const _kBadFrameOnlyStream =
    'data: {"choices":[{"delta":{"content":"半截\n\n'
    'data: {"choices":{"delta":{"content":"另一帧坏的\n\n'
    'data: [DONE]\n\n';

/// 真·空流：只有 [DONE]。
const _kPureDoneStream = 'data: [DONE]\n\n';

/// 好坏混流：一帧正常 content + 一帧畸形 + [DONE]。
const _kMixedStream =
    'data: {"choices":[{"delta":{"content":"你好呀"}}]}\n\n'
    'data: {"choices":[{"delta":{"content":"坏帧\n\n'
    'data: [DONE]\n\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_secureChannel, null);
    messenger.setMockMethodCallHandler(_connChannel, null);
  });

  // 非 deepseek 模型：不触发 C94 空流降级，读数只反映单次尝试。
  const model = 'glm-4-flash';

  test('坏帧 + [DONE]（零 content）⇒ 计数与首帧摘要留痕，不抛', () async {
    final adapter = _SseScriptAdapter([_sse(_kBadFrameOnlyStream)]);
    final client = _client(adapter, model);
    final collector = _Collector();

    await client.streamChat(const [
      ChatMessage(role: 'user', content: 'hi'),
    ], collector.call);

    expect(client.lastSseBadFrames.hadBadFrames, isTrue, reason: '坏帧必须被留下痕迹');
    expect(client.lastSseBadFrames.count, 2);
    expect(client.lastSseBadFrames.sample, isNotNull);
    expect(client.lastSseBadFrames.sample, contains('choices'));
    expect(collector.tokens, isEmpty);
    expect(collector.isDoneCount, 1);
  });

  test('真·空流（只有 [DONE]）⇒ 计数 0（与坏帧可分辨）', () async {
    final adapter = _SseScriptAdapter([_sse(_kPureDoneStream)]);
    final client = _client(adapter, model);
    final collector = _Collector();

    await client.streamChat(const [
      ChatMessage(role: 'user', content: 'hi'),
    ], collector.call);

    expect(client.lastSseBadFrames.hadBadFrames, isFalse, reason: '真空流不得被记成坏帧');
    expect(client.lastSseBadFrames.count, 0);
    expect(client.lastSseBadFrames.sample, isNull);
    expect(collector.isDoneCount, 1);
  });

  test('好坏混流 ⇒ 正常内容照常投递，坏帧计数 1（留痕不改输出）', () async {
    final adapter = _SseScriptAdapter([_sse(_kMixedStream)]);
    final client = _client(adapter, model);
    final collector = _Collector();

    await client.streamChat(const [
      ChatMessage(role: 'user', content: 'hi'),
    ], collector.call);

    expect(collector.tokens, ['你好呀']);
    expect(client.lastSseBadFrames.count, 1);
    expect(collector.isDoneCount, 1);
  });
}
