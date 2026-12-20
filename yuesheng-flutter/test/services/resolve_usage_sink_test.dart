// ─────────────────────────────────────────────────────────────
// resolve_usage_sink_test — B4 用量出口归一（T-20261220-04）
//
// 归一前：`usageSink ?? kSharedLlmUsageMonitor.record` ⇒ 生产恒注入落库出口，
//         进程内累计器**永远空转**，「二选一还是叠加」没人能答。
// 归一后：`resolveUsageSink()` 是唯一答案 —— 共享累计器恒收一笔，
//         注入出口另收同一笔；不注入时只有共享累计器（与旧缺省一致）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/llm_usage.dart';
import 'package:writingcoach/services/llm_usage_monitor.dart';

LlmUsage _usage({int prompt = 10, int completion = 5}) => LlmUsage(
  promptTokens: prompt,
  completionTokens: completion,
  cachedTokens: 0,
  reasoningTokens: 0,
);

void main() {
  setUp(() => kSharedLlmUsageMonitor.reset());

  test('不注入 ⇒ 等价旧缺省：只记共享累计器', () {
    final sink = resolveUsageSink();
    final before = kSharedLlmUsageMonitor.totals.calls;
    sink(_usage(), LlmUsageKind.chat);
    expect(kSharedLlmUsageMonitor.totals.calls, before + 1);
    expect(kSharedLlmUsageMonitor.totals.promptTokens, 10);
  });

  test('注入 ⇒ 叠加而非二选一：共享累计器与注入出口收到同一笔', () {
    final got = <LlmUsage>[];
    final sink = resolveUsageSink(injected: (usage, kind) => got.add(usage));
    sink(_usage(prompt: 120, completion: 30), LlmUsageKind.chat);

    expect(got, hasLength(1), reason: '注入出口必须收到');
    expect(got.single.promptTokens, 120);
    expect(
      kSharedLlmUsageMonitor.totals.promptTokens,
      120,
      reason: '共享累计器也必须收到（归一的要点：生产不再空转）',
    );
    expect(kSharedLlmUsageMonitor.totals.calls, 1);
  });

  test('注入出口抛错不吞共享那一路（两路各自负责「永不抛出」）', () {
    final sink = resolveUsageSink(
      injected: (usage, kind) => throw StateError('writer 炸了'),
    );
    // 注入实现自己吞异常是它的事；解析链不与它共用 try，故此处预期抛出，
    // 但共享累计器已在前面收到 —— 顺序保证「观测旁路不互相拖累」。
    expect(() => sink(_usage(), LlmUsageKind.chat), throwsA(isA<StateError>()));
    expect(kSharedLlmUsageMonitor.totals.calls, 1);
  });
}
