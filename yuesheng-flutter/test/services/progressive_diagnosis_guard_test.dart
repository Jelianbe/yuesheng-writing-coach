// 批 B · 分片链合并前闸（ProgressiveDiagnosisFailed）单测
//
// 覆盖「未收到分片诊断笔记…请补充材料」那一类事故的根因：
//   改前：所有分片都失败 / 短章零笔记时，仍把空笔记喂给合并模型 → 模型吐出
//         内部口径的话，既烧一次调用又把责任推给学员。
//   改后：合并前先判「这次有没有可能产出判词」，没可能就抛 ProgressiveDiagnosisFailed，
//         合并模型**一次都不调**。
//
// 负向臂（不许假绿）：同一组里「长章零笔记」与「正常有笔记」必须照常进入合并。

// ignore_for_file: prefer_initializing_formals

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';
import 'package:writingcoach/services/progressive_diagnosis_guard.dart';

class _FakeLlmClient extends LlmClient {
  final String _chatResponse;
  final List<List<ChatMessage>> streamMessages = [];

  _FakeLlmClient({String chatResponse = '{"notes":[]}'})
    : _chatResponse = chatResponse;

  @override
  Future<String> chatCompletion(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
  }) async => _chatResponse;

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    streamMessages.add(messages);
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

Future<ProgressiveResult?> _run(_FakeLlmClient fake, String content) {
  return runProgressiveDiagnosis(
    content: content,
    title: '闸测试',
    llmClient: fake,
    onContent: (_) {},
    forceChunked: true,
  );
}

void main() {
  group('分片链合并前闸', () {
    test('全部分片失败 ⇒ 抛 all_chunks_failed，且合并模型一次都不调', () async {
      final fake = _FakeLlmClient(chatResponse: '这不是 JSON，模型在拒绝作答');
      await expectLater(
        _run(fake, '字' * 80),
        throwsA(
          isA<ProgressiveDiagnosisFailed>()
              .having((e) => e.kind, 'kind', 'all_chunks_failed')
              .having((e) => e.userMessage, 'userMessage', contains('再试一次'))
              .having(
                (e) => e.userMessage,
                'userMessage',
                isNot(contains('补充材料')),
              ),
        ),
      );
      expect(fake.streamMessages, isEmpty);
    });

    test('短章（<300 字）零笔记 ⇒ 抛 too_short，且合并模型一次都不调', () async {
      final fake = _FakeLlmClient();
      await expectLater(
        _run(fake, '字' * 80),
        throwsA(
          isA<ProgressiveDiagnosisFailed>().having(
            (e) => e.kind,
            'kind',
            'too_short',
          ),
        ),
      );
      expect(fake.streamMessages, isEmpty);
    });

    test('长章零笔记 ⇒ 不拦，照常进入合并（不误伤真正干净的章）', () async {
      final fake = _FakeLlmClient();
      final result = await _run(fake, '字' * 400);
      expect(result, isNotNull);
      expect(fake.streamMessages, hasLength(1));
    });

    test('有用笔记 ⇒ 照常合并并返回结果', () async {
      final fake = _FakeLlmClient(
        chatResponse:
            '{"notes":[{"syndromeId":"P001","description":"情绪标签化","evidence":["她很愤怒"],"severity":"L1"}]}',
      );
      final result = await _run(fake, '字' * 400);
      expect(result, isNotNull);
      expect(result!.failedChunks, 0);
      expect(fake.streamMessages, hasLength(1));
    });
  });
}
