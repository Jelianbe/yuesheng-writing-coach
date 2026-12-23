// ─────────────────────────────────────────────────────────────
// cross_piece_review_gate_test — 跨片复核编排闸单测
//
// 复核闸 6 例：① 空 items ⇒ 零调用；② 正文空 ⇒ 零调用；③ 未知 id 丢弃；
//   ④ 缺失 id 记 unjudged 且展示不变；⑤ 撤回项剔除但全量计数不变；
//   ⑥ 异常 ⇒ 全 unjudged、展示不变。
// 地板 2 例：⑦ 上屏 2 条 ⇒ 触发 observation_floor_breach；⑧ 上屏 3 条 ⇒ 不触发。
// 空态文案 1 例：⑨ 展示 0 / 总数 6 / 撤回 2，文案带条数且不含「未发现显著问题」。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/services/cross_piece_review_gate.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_retry.dart';
import 'package:writingcoach/types/teaching_types.dart';

// ── 计数 Fake LLM ─────────────────────────────────────────────

class _CountingLlm extends LlmClient {
  _CountingLlm({this.response, this.error});

  final String? response;
  final Exception? error;
  int calls = 0;
  List<ChatMessage> captured = [];

  @override
  Future<ChatCompletionResult> chatCompletionWithMeta(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    dynamic cancelToken,
    LlmRetryPolicy retryPolicy = LlmRetryPolicy.standard,
  }) async {
    calls++;
    captured = messages;
    if (error != null) throw error!;
    return ChatCompletionResult(content: response ?? '', finishReason: 'stop');
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    dynamic cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

// ── 夹具 ──────────────────────────────────────────────────────

const _evidence = '雨夜，主角独自走在长街上';

Syndrome _syndrome(int i) => Syndrome(
  syndromeId: 'P00${i + 2}',
  name: '问题${i + 1}',
  severity: Severity.l2,
  // D′ 共现裁决硬兜底：证据必须互不相交，避免夹具里同一条引文被
  // D1（P002·P004）按 Jaccard=1 裁掉而污染复核闸的撤回/未知 id 逻辑断言。
  evidence: ['复核闸夹具引文 ${i + 1}（互不相交，不触发共现合并）'],
  explanation: '现象说明 ${i + 1}',
);

ParsedDiagnosis _diag({int count = 3}) => ParsedDiagnosis(
  syndromes: List.generate(count, _syndrome),
  suggestedActions: const [],
  confidence: 0.8,
);

typedef _Event = (String, Map<String, Object?>);

void main() {
  late AppDatabase db;
  late AppStateRepository appStateRepo;
  late ErrorLogRepository errorLogRepo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appStateRepo = AppStateRepository(db);
    errorLogRepo = ErrorLogRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  CrossPieceReviewGate buildGate(_CountingLlm llm, {List<_Event>? sink}) {
    return CrossPieceReviewGate(
      llmClient: llm,
      appStateRepo: appStateRepo,
      errorLogRepo: errorLogRepo,
      eventSink: sink == null ? null : (name, ctx) => sink.add((name, ctx)),
    );
  }

  group('复核闸', () {
    test('① items 空 ⇒ 零调用', () async {
      final llm = _CountingLlm(response: '{"verdicts":[]}');
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 0),
        chapterText: '整章正文',
      );
      expect(llm.calls, 0);
      expect(result.displayedCount, 0);
    });

    test('② 正文空 ⇒ 零调用', () async {
      final llm = _CountingLlm(response: '{"verdicts":[]}');
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: '',
      );
      expect(llm.calls, 0);
      expect(result.displayedCount, 3);
    });

    test('③ 未知 id 丢弃（不混进上屏清单）', () async {
      final llm = _CountingLlm(
        response: '{"verdicts":[{"id":"P999#1","verdict":"撤回"}]}',
      );
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: _evidence,
      );
      expect(llm.calls, 1);
      expect(result.withdrawnSyndromeIds, isEmpty);
      expect(result.displayedCount, 3);
    });

    test('④ 缺失 id 记 unjudged 且展示不变', () async {
      final llm = _CountingLlm(
        response: '{"verdicts":[{"id":"P002#1","verdict":"维持"}]}',
      );
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: _evidence,
      );
      expect(result.unjudged, 2);
      expect(result.withdrawnSyndromeIds, isEmpty);
      expect(result.displayedCount, 3);
    });

    test('⑤ 撤回项从展示剔除，但全量计数不变', () async {
      final llm = _CountingLlm(
        response: '{"verdicts":[{"id":"P002#1","verdict":"撤回"}]}',
      );
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: _evidence,
      );
      expect(result.withdrawnSyndromeIds, ['P002']);
      expect(result.displayedCount, 2);
      expect(result.total, 3);
      expect(result.kept, 0);
      expect(result.withdrawn, 1);

      // KV 落库：计数 + 复核层面撤回 id 留存。
      final raw = await appStateRepo.getValue('xreview:m1');
      expect(raw, isNotNull);
      final persisted = jsonDecode(raw!) as Map<String, dynamic>;
      expect(persisted['n'], 3);
      expect(persisted['withdrawn'], 1);
      expect(persisted['withdrawnIds'], ['P002#1']);
    });

    test('⑥ 异常 ⇒ 全 unjudged、展示不变（一条都不撤）', () async {
      final llm = _CountingLlm(error: Exception('网络超时'));
      final gate = buildGate(llm);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: _evidence,
      );
      expect(llm.calls, 1);
      expect(result.unjudged, 3);
      expect(result.withdrawnSyndromeIds, isEmpty);
      expect(result.displayedCount, 3);
    });

    test('⑩ G-08：装配复核项前滤掉未核引文；条目保留、编造引文不进请求', () async {
      const backed = '雨夜主角独自走在长街上';
      const fabricated = '宗祠前跪了一整夜';
      final llm = _CountingLlm(
        response: '{"verdicts":[{"id":"P002#1","verdict":"维持"}]}',
      );
      final gate = buildGate(llm);
      final diagnosis = ParsedDiagnosis(
        syndromes: [
          Syndrome(
            syndromeId: 'P002',
            name: '问题1',
            severity: Severity.l2,
            evidence: const [backed, fabricated],
            explanation: '现象说明 1',
          ),
        ],
        suggestedActions: const [],
        confidence: 0.8,
      );
      await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: diagnosis,
        chapterText: '雨夜主角独自走在长街上，雨一直下到后半夜。',
      );
      expect(llm.calls, 1);
      final userContent = llm.captured.last.content;
      expect(userContent, contains(backed));
      expect(userContent, isNot(contains(fabricated)));
    });
  });

  group('地板机制', () {
    test('⑦ 上屏 2 条 ⇒ 触发 observation_floor_breach', () async {
      final events = <_Event>[];
      final llm = _CountingLlm(
        response:
            '{"verdicts":[{"id":"P002#1","verdict":"维持"},{"id":"P003#2","verdict":"维持"}]}',
      );
      final gate = buildGate(llm, sink: events);
      final result = await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 2),
        chapterText: _evidence,
      );
      expect(result.displayedCount, 2);
      expect(events, hasLength(1));
      expect(events.first.$1, 'observation_floor_breach');
      expect(events.first.$2['displayed'], 2);
      expect(events.first.$2['total'], 2);
    });

    test('⑧ 上屏 3 条 ⇒ 不触发', () async {
      final events = <_Event>[];
      final llm = _CountingLlm(
        response:
            '{"verdicts":[{"id":"P002#1","verdict":"维持"},{"id":"P003#2","verdict":"维持"},{"id":"P004#3","verdict":"维持"}]}',
      );
      final gate = buildGate(llm, sink: events);
      await gate.runOnce(
        sessionId: 's1',
        messageId: 'm1',
        diagnosis: _diag(count: 3),
        chapterText: _evidence,
      );
      expect(events, isEmpty);
    });
  });

  group('空态文案', () {
    test('⑨ 展示 0 / 总数 6 / 撤回 2：文案带条数，不把撤回说成没问题', () {
      final copy = reviewWithdrawnEmptyCopy(
        displayed: 0,
        total: 6,
        withdrawn: 2,
      );
      expect(copy, isNotNull);
      expect(copy!.contains('6'), isTrue);
      expect(copy.contains('2'), isTrue);
      expect(copy.contains('未发现显著问题'), isFalse);
    });
  });
}
