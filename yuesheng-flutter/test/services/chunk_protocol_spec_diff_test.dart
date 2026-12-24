// ignore_for_file: avoid_print
// ─────────────────────────────────────────────────────────────────────────
// S2-1 等价判据：分块帧 / merge 帧协议键收口到单一声明后，装配后提示词与
// 派生样板段仍钉在切换前实测的 golden 上（len + sha256 双证）。
//
// 判据口径同 C-1（diagnosis_protocol_spec_diff_test.dart）：以**装配后可观测串**
// 为准——`kChunkSystemPrompt`（默认参数）与 `buildMergePrompt(const [])` 默认产物；
// 派生器样板段另钉一份 len + sha256。本文件不吃快照，UPDATE_SNAPSHOTS 不适用；
// 改期望值 ≡ 声明行为变更，须先核现网协议再回改。
// 切片定位失败一律 throw（fail-closed），不许 fallback 到空串或跳过。
// ─────────────────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_protocol_spec.dart';
import 'package:writingcoach/services/diagnosis_protocol_spec.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';

/// 分块样板段 golden（切换前实测：长度 425）。
const int kGoldenExampleLen = 425;
const String kGoldenExampleSha256 =
    'bf5661231fbc65744406899faff0c1bdedaa545b18af32b2806e46b518c7f2f4';

/// `kChunkSystemPrompt` 默认产物 golden（2026-12-24 AC3④ 重钉：
/// 10004 → 10010；P018 oneLine 宽口径「高频词反复」收窄为「短篇内连接词/副词反复」，
/// chunk 帧 :180 嵌 oneLine ⇒ 帧长 +6；2026-12-23 上一值 10004 为 D′ 共现裁决块注入）。
const int kGoldenChunkLen = 10010;
const String kGoldenChunkSha256 =
    '47ab9a0811eabf80da7b677fcf5fd9f881f8c29f08a1e0f42d27d341e7463466';

/// `buildMergePrompt(const [])` 默认产物 golden
/// （T-20261219-21 重钉：3477 → 3616，merge 输出要求新增 current_goals 一行）。
const int kGoldenMergeLen = 3616;
const String kGoldenMergeSha256 =
    '670113117728e639a0a2230be76fa90d3b5ac3abeffd09bb30cda239bd0b204b';

const String _startMark = '只输出纯JSON对象：\n';
const String _endMark = '\n\nuncertain 字段说明';

String _sha256(String s) => sha256.convert(utf8.encode(s)).toString();

/// 抽出一段文本里出现的全部帧键名（引号包裹的 camel / snake 标识符），保持原顺序。
List<String> _keysIn(String text) {
  final re = RegExp(r'"([A-Za-z_][A-Za-z0-9_]*)":');
  return re.allMatches(text).map((m) => m.group(1)!).toList();
}

/// 从 `kChunkSystemPrompt` 里切出样板 JSON 段：起点为前缀标记之后，
/// 终点为后缀散文标记之前。定位失败即抛错，不静默降级。
String _sliceExample(String prompt) {
  final s0 = prompt.indexOf(_startMark);
  final bodyStart = s0 + _startMark.length;
  final e0 = prompt.indexOf(_endMark, bodyStart);
  if (s0 < 0 || e0 <= bodyStart) {
    throw StateError(
      '样板段切片定位失败：start=$s0 end=$e0。'
      '前缀/后缀标记形态已变，须先核 chunk_prompt.dart 的 _kChunkOutputFormat，'
      '不许 fallback 到空串继续比对。',
    );
  }
  return prompt.substring(bodyStart, e0);
}

/// 样板段扁平键序：note 字段（kChunkNoteFields 顺序）→ 排除对象字段
/// （kChunkExcludedFields）→ redirect 字面量三字段 → 例外引文键。
/// redirect 对象三字段归 syndrome_redirect 净化域，本文件不声明，顺序在此钉住。
const List<String> kExpectedFlatKeys = [
  ChunkNoteFields.notes,
  ChunkNoteFields.syndromeId,
  ChunkNoteFields.description,
  ChunkNoteFields.evidence,
  ChunkNoteFields.severity,
  ChunkNoteFields.uncertain,
  ChunkNoteFields.excluded,
  DiagnosisFields.syndromeId,
  DiagnosisFields.reason,
  'redirect',
  DiagnosisFields.syndromeId,
  'action_id',
  'text',
  ChunkNoteFields.exceptionQuotes,
];

void main() {
  late String chunkPrompt;
  late String mergePrompt;
  late String example;

  setUp(() {
    chunkPrompt = kChunkSystemPrompt;
    mergePrompt = buildMergePrompt(const []);
    example = renderChunkNoteExample();
  });

  group('1 装配产物 golden（分块帧 + merge 帧 + 样板段）', () {
    test('样板段长度与摘要钉在 golden', () {
      print(
        '[chunk-protocol-spec] example len=${example.length} '
        'sha256=${_sha256(example)}',
      );
      expect(
        example.length,
        equals(kGoldenExampleLen),
        reason: '样板段长度与 golden 不一致。',
      );
      expect(
        _sha256(example),
        equals(kGoldenExampleSha256),
        reason: '样板段摘要与 golden 不一致；长度见上方读数。',
      );
    });

    test('kChunkSystemPrompt 默认产物长度与摘要钉在 golden', () {
      print(
        '[chunk-protocol-spec] chunk   len=${chunkPrompt.length} '
        'sha256=${_sha256(chunkPrompt)}',
      );
      expect(
        chunkPrompt.length,
        equals(kGoldenChunkLen),
        reason: '分块提示词长度与 golden 不一致。',
      );
      expect(
        _sha256(chunkPrompt),
        equals(kGoldenChunkSha256),
        reason: '分块提示词摘要与 golden 不一致；长度见上方读数。',
      );
    });

    test('buildMergePrompt 默认产物长度与摘要钉在 golden', () {
      print(
        '[chunk-protocol-spec] merge   len=${mergePrompt.length} '
        'sha256=${_sha256(mergePrompt)}',
      );
      expect(
        mergePrompt.length,
        equals(kGoldenMergeLen),
        reason: 'merge 提示词长度与 golden 不一致。',
      );
      expect(
        _sha256(mergePrompt),
        equals(kGoldenMergeSha256),
        reason: 'merge 提示词摘要与 golden 不一致；长度见上方读数。',
      );
    });

    test('分块提示词内嵌的样板段与渲染产物逐字符相同（标记结构未坏）', () {
      expect(
        _sliceExample(chunkPrompt),
        equals(example),
        reason: '提示词切片与派生样板不一致。',
      );
    });
  });

  group('2 字段声明自检', () {
    test('样板段扁平键序与声明逐个相等', () {
      expect(
        _keysIn(example),
        equals(kExpectedFlatKeys),
        reason: '扁平键集合或顺序与声明不一致。',
      );
    });

    test('note 字段与排除对象字段的键序、条数与声明一致', () {
      expect(
        kChunkNoteFields.map((f) => f.key).toList(),
        equals([
          ChunkNoteFields.syndromeId,
          ChunkNoteFields.description,
          ChunkNoteFields.evidence,
          ChunkNoteFields.severity,
          ChunkNoteFields.uncertain,
          ChunkNoteFields.excluded,
          ChunkNoteFields.exceptionQuotes,
        ]),
      );
      expect(
        kChunkExcludedFields.map((f) => f.key).toList(),
        equals([DiagnosisFields.syndromeId, DiagnosisFields.reason]),
      );
    });

    test('嵌套组的 sample 必须为空串（禁止同文件存第二份嵌套样板）', () {
      for (final key in kChunkGroupKeys) {
        final field = kChunkNoteFields.firstWhere((f) => f.key == key);
        expect(
          field.sample,
          isEmpty,
          reason:
              '嵌套组 `$key` 的 sample 非空 = 同文件出现第二份嵌套样板，'
              '改声明时样板不会跟着变。',
        );
      }
    });

    test('短名别名与声明本体逐条相等', () {
      expect(kChunkNotesKey, ChunkNoteFields.notes);
      expect(kChunkSyndromeIdKey, ChunkNoteFields.syndromeId);
      expect(kChunkDescriptionKey, ChunkNoteFields.description);
      expect(kChunkEvidenceKey, ChunkNoteFields.evidence);
      expect(kChunkSeverityKey, ChunkNoteFields.severity);
      expect(kChunkUncertainKey, ChunkNoteFields.uncertain);
      expect(kChunkExcludedKey, ChunkNoteFields.excluded);
      expect(kChunkExceptionQuotesKey, ChunkNoteFields.exceptionQuotes);
      expect(kPendingContextKey, MergeFrameFields.pendingContext);
    });

    test('merge 默认产物消费了新声明的 pending_context 键', () {
      expect(mergePrompt, contains(MergeFrameFields.pendingContext));
    });
  });

  group('3 元断言（防删字段让测试变空）', () {
    test('各组条数与声明一致', () {
      expect(kChunkNoteFields.length, equals(7));
      expect(kChunkExcludedFields.length, equals(2));
      expect(kChunkGroupKeys.length, equals(1));
    });
  });
}
