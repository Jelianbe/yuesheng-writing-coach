// ─────────────────────────────────────────────────────────────
// T-20261203-02 · 阶段 A：分块链行为验收的**执行点**（常驻 live-tag 探针）
//
// 为什么带 live / external 标签：`scripts/_run_flutter_test.sh` 固定附加
// `--exclude-tags live,external`（门禁口径的单一真源）⇒ 本文件不进例集、
// 不改 `count` / `suite_fingerprint`、**不需要重钉任何基线**。
//
// 本文件只证明一件事：**分块链的执行点存在且可达**（Fake 驱动，不需要 key）。
// 阶段 B（真模型读数）只需把 [_ChunkProbeFakeLlmClient] 换成真 `LlmClient`
// 并沿用 `--dart-define=YS_TEST_KEY` 注入，四条断言逐字不动。
//
// 四条断言各自「什么情况下会变红」（本文件的验收标准，不是注释装饰）：
//   A-1 分块相位真被触达          ← 样本压到 kDiagnosisChunkThreshold 以下 ⇒ 红
//   A-2 snapshotWriter 真被调用   ← 不传 writer（payload 捕获为 null）   ⇒ 红
//   A-3 uncertain 是字段实值      ← 序列化成字符串 `"true"`              ⇒ 红
//   A-4 三条补语各一次且不泛化    ← 摘掉 P027 那句 / 泛化到全表         ⇒ 红
//
// 四条断言共用**一次**链路执行（`setUpAll`）：阶段 B 换真客户端时，
// 一次真实调用即可服务四条断言，不必为每条断言各发一次请求。
// ─────────────────────────────────────────────────────────────

@Tags(['live', 'external'])
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';
import 'package:writingcoach/services/syndrome_registry.dart';

// ── 探针样本（> kDiagnosisChunkThreshold，否则分块链根本不会被进入）──

/// 固定句，用于把每段填到 [_kProbeParagraphChars] 字符。
const String _kProbeSentence =
    '夜色压在城墙上，风从箭孔里灌进来，吹得灯火忽明忽暗。他握紧刀柄，听见远处的更鼓声一下一下敲过来。';

/// 单段正文字符数。
const int _kProbeParagraphChars = 340;

/// 段落数（16 段 ⇒ 约 5.5k 字符；压到 11 段即低于 4,000 ⇒ A-1 的变异位）。
const int _kProbeParagraphs = 16;

String _makeLongContent() {
  final sb = StringBuffer();
  for (var i = 0; i < _kProbeParagraphs; i++) {
    if (i > 0) sb.write('\n\n');
    sb.write('第${i + 1}段：');
    final body = StringBuffer();
    while (body.length < _kProbeParagraphChars) {
      body.write(_kProbeSentence);
    }
    sb.write(body.toString().substring(0, _kProbeParagraphChars));
  }
  return sb.toString();
}

// ── Fake 客户端：分块相位计数 + 逐块消息捕获 ──

class _ChunkProbeFakeLlmClient extends LlmClient {
  /// 分块相位（chatCompletion）被调用次数 —— A-1 的唯一观测点。
  int chunkCalls = 0;

  /// 每次分块调用的完整消息序列（A-4 取第 0 条 system = 分块 system prompt）。
  final List<List<ChatMessage>> chunkCallMessages = <List<ChatMessage>>[];

  @override
  Future<String> chatCompletion(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
  }) async {
    chunkCalls++;
    chunkCallMessages.add(List<ChatMessage>.of(messages));
    // 第 1 块给「判不了」（uncertain=true），第 2 块起给「判了」（false）——
    // A-3 要求同时读到 true 与 false 两种**字段实值**，否则常量也能通过。
    if (chunkCalls == 1) {
      return '{"notes":[{"syndromeId":"P023","description":"设定接缝处前后冲突",'
          '"evidence":["证据一"],"severity":"L2","uncertain":true,"excluded":[]}]}';
    }
    return '{"notes":[{"syndromeId":"P003","description":"叙述视角越界",'
        '"evidence":["证据二"],"severity":"L2","uncertain":false,"excluded":[]}]}';
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    callback(const LlmStreamResponse(content: '合并完成', isDone: false));
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

// ── 一次链路执行的产物 ──

class _ProbeRun {
  _ProbeRun({required this.fake, required this.result, required this.snapshot});

  final _ChunkProbeFakeLlmClient fake;
  final ProgressiveResult? result;

  /// 显式 `snapshotWriter` 捕获到的 merge 快照载荷（未被调用 ⇒ null）。
  final Map<String, dynamic>? snapshot;
}

Future<_ProbeRun> _runProbe() async {
  final fake = _ChunkProbeFakeLlmClient();
  Map<String, dynamic>? snapshot;
  final result = await runProgressiveDiagnosis(
    content: _makeLongContent(),
    title: '探针样本',
    onContent: (_) {},
    llmClient: fake,
    // A-2 的观测点：显式传 writer，不依赖 error_logs 缺省通道。
    snapshotWriter: (Map<String, dynamic> payload) => snapshot = payload,
  );
  return _ProbeRun(fake: fake, result: result, snapshot: snapshot);
}

// ── 解析辅助 ──

int _countOccurrences(String haystack, String needle) {
  if (needle.isEmpty) return 0;
  var count = 0;
  var from = 0;
  while (true) {
    final idx = haystack.indexOf(needle, from);
    if (idx < 0) return count;
    count++;
    from = idx + needle.length;
  }
}

String? _lineStartingWith(String text, String prefix) {
  for (final line in const LineSplitter().convert(text)) {
    if (line.startsWith(prefix)) return line;
  }
  return null;
}

/// 从 merge prompt 的 ```json 围栏里**解码**出各分片 notes（不是文本匹配）。
List<Map<String, dynamic>> _notesFromMergePrompt(String prompt) {
  final notes = <Map<String, dynamic>>[];
  final fences = RegExp(r'```json\n([\s\S]*?)\n```').allMatches(prompt);
  for (final f in fences) {
    final decoded = jsonDecode(f.group(1)!);
    if (decoded is Map<String, dynamic> && decoded['notes'] is List) {
      notes.addAll(
        (decoded['notes'] as List).whereType<Map<String, dynamic>>(),
      );
    }
  }
  return notes;
}

// ── 四条断言 ──

void main() {
  late _ProbeRun run;

  setUpAll(() async {
    run = await _runProbe();
  });

  test('A-1 分块相位真被触达（chunkCalls ≥ 1，且样本确实超过分块阈值）', () {
    final content = _makeLongContent();
    expect(
      content.length,
      greaterThan(kDiagnosisChunkThreshold),
      reason:
          'A-1 前置：样本长度 ${content.length} 未超过 kDiagnosisChunkThreshold='
          '$kDiagnosisChunkThreshold ⇒ 分块链不可能被进入，后续三条断言全部空转',
    );
    expect(
      run.fake.chunkCalls,
      greaterThanOrEqualTo(1),
      reason:
          'A-1：分块相位一次都没被调用（chunkCalls=${run.fake.chunkCalls}）'
          ' ⇒ 「进了分块链」是假的',
    );
    expect(
      run.result,
      isNotNull,
      reason: 'A-1：runProgressiveDiagnosis 返回 null ⇒ 走的是单次链路，未进分块链',
    );
    expect(
      run.result!.chunkCount,
      greaterThanOrEqualTo(2),
      reason:
          'A-1：样本超阈值但只切出 ${run.result!.chunkCount} 块'
          '（切窗策略退化 ⇒ 分块相位形同单块）',
    );
  });

  test('A-2 snapshotWriter 真被调用（merge 快照载荷非 null）', () {
    expect(
      run.snapshot,
      isNotNull,
      reason:
          'A-2：显式传入的 snapshotWriter 未被调用（payload 捕获为 null）'
          ' ⇒ merge 阶段没有可观测出口',
    );
    expect(
      run.snapshot!['purpose'],
      'diagnosis_merge',
      reason: 'A-2：快照载荷 purpose 不是 diagnosis_merge（取到了别的通道）',
    );
    expect(
      run.snapshot!['chunk_count'],
      run.fake.chunkCalls,
      reason:
          'A-2：快照 chunk_count=${run.snapshot!['chunk_count']} 与实际分块调用数 '
          '${run.fake.chunkCalls} 不一致 ⇒ 快照不是这次 merge 的',
    );
  });

  test('A-3 payload 里 uncertain 是字段实值（逐 note 可读出 bool，非文本出现）', () {
    final snapshot = run.snapshot;
    expect(snapshot, isNotNull, reason: 'A-3：无快照载荷 ⇒ 读不到 merge 输入');
    final prompt = snapshot!['merge_prompt'] as String;
    final notes = _notesFromMergePrompt(prompt);
    expect(
      notes,
      isNotEmpty,
      reason: 'A-3：merge prompt 里解码不出任何分片 note ⇒ 后续逐 note 检查为空转',
    );
    for (final n in notes) {
      expect(
        n.containsKey('uncertain'),
        isTrue,
        reason:
            'A-3：note ${n['syndromeId']} 缺 uncertain 字段'
            ' ⇒ merge 阶段读不到「我判不了」',
      );
      expect(
        n['uncertain'],
        isA<bool>(),
        reason:
            'A-3：note ${n['syndromeId']} 的 uncertain 不是布尔字段实值'
            '（实际 ${n['uncertain'].runtimeType}: ${n['uncertain']}）',
      );
    }
    final values = notes.map((n) => n['uncertain'] as bool).toSet();
    expect(
      values,
      containsAll(<bool>[true, false]),
      reason:
          'A-3：只取到 $values ⇒ 无法区分「字段实值」与「常量占位」'
          '（真值与缺省值必须同时出现）',
    );
  });

  test('A-4 三条补语各出现一次且不泛化（P023 / P027 / P030）', () {
    expect(
      run.fake.chunkCallMessages,
      isNotEmpty,
      reason: 'A-4：没有任何分块调用 ⇒ 取不到分块 system prompt',
    );
    final firstCall = run.fake.chunkCallMessages.first;
    expect(
      firstCall.first.role,
      'system',
      reason: 'A-4：分块首条消息不是 system（角色序列变了，补语注入点随之改变）',
    );
    final sysPrompt = firstCall.first.content;

    const dualLayerIds = <String>['P023', 'P027', 'P030'];
    final clauses = <String>[];
    for (final id in dualLayerIds) {
      final record = kSyndromeRegistry.firstWhere(
        (s) => s.id == id,
        orElse: () => throw StateError('注册表里没有 $id'),
      );
      // 防误删（一）：注册表里的补语本体必须存在。
      expect(
        record.chunkDualLayerClause,
        isNotNull,
        reason: 'A-4 防误删：$id 的 chunkDualLayerClause 在注册表中缺失',
      );
      final clause = record.chunkDualLayerClause!;
      clauses.add(clause);
      // 防误删（二）：补语必须真的进了发给模型的分块 system prompt。
      expect(
        _countOccurrences(sysPrompt, clause),
        1,
        reason:
            'A-4：$id 的补语在分块 system prompt 中出现 '
            '${_countOccurrences(sysPrompt, clause)} 次（应为 1）',
      );
      // 防泛化/搬走：补语必须挂在该症候自己的判定要点行上。
      final ownLine = _lineStartingWith(sysPrompt, '- $id ');
      expect(ownLine, isNotNull, reason: 'A-4：分块 system prompt 里没有 $id 的判定要点行');
      expect(
        ownLine!.contains(clause),
        isTrue,
        reason: 'A-4：$id 的补语不在它自己的判定要点行上（被搬到了别处）',
      );
    }

    // 防泛化（对照）：没有补语的症候，其判定要点行不得出现任一补语。
    final checked = <String>[];
    for (final s in kSyndromeRegistry) {
      if (s.chunkDualLayerClause != null) continue;
      final line = _lineStartingWith(sysPrompt, '- ${s.id} ');
      if (line == null) continue; // 该症候未进本片要点清单（降级/不报集合剔除）
      checked.add(s.id);
      for (final clause in clauses) {
        expect(
          line.contains(clause),
          isFalse,
          reason: 'A-4 防泛化：无补语的 ${s.id} 判定要点行里出现了补语 $clause',
        );
      }
    }
    expect(
      checked.length,
      greaterThanOrEqualTo(5),
      reason: 'A-4：对照样本只有 ${checked.length} 条 ⇒ 防泛化断言近乎空转',
    );
  });
}
