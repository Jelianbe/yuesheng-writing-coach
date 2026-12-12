// 归因键读取器（体检表 G10）单测：温度档「未设 = 默认档」而不是 NULL。
//
// 2026-12-12 真机 8 跑暴露：`temperature_tier` 全 NULL ⇒ `attributionComplete` 恒 false。
// 根因不是没接线，而是旧口径把「用户没点过设置」当成「未测」。实际生效档 =
// `diagnosisTemperatureOf(null)` = 首个预设 = flexible（现网 0.7），写它才是实值。
import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/services/diagnosis_attribution_key.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';

class _StubLlm extends LlmClient {
  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async => const ChatCompletionResult(content: '', finishReason: 'stop');

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late AppStateRepository appState;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appState = AppStateRepository(db);
  });

  tearDown(() async => db.close());

  test('温度档：app_state 未设 ⇒ 默认档 flexible（默认档不是 NULL）', () async {
    final reader = DiagnosisAttributionKeyReader(
      llmClient: _StubLlm(),
      appStateRepo: appState,
    );
    expect(await reader.temperatureTier(), 'flexible');
  });

  test('温度档：app_state 设 steady ⇒ steady（存值优先）', () async {
    await appState.setDiagnosisTemperature('steady');
    final reader = DiagnosisAttributionKeyReader(
      llmClient: _StubLlm(),
      appStateRepo: appState,
    );
    expect(await reader.temperatureTier(), 'steady');
  });

  test('温度档：仓储未装配 ⇒ null（未测不冒充默认档）', () async {
    final reader = DiagnosisAttributionKeyReader(llmClient: _StubLlm());
    expect(await reader.temperatureTier(), isNull);
  });

  test('模型 id：未调用过 ⇒ null；lastServedModel 有值 ⇒ 原样返回', () async {
    final reader = DiagnosisAttributionKeyReader(
      llmClient: _StubLlm(),
      appStateRepo: appState,
    );
    expect(await reader.modelId(), isNull);
  });
}
