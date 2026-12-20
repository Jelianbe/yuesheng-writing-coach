// ─────────────────────────────────────────────────────────────
// json_extract_diff_test — JSON 提取归一的**差分对拍**（T-20261220-04 B1）
//
// 做法：把四套旧提取逐套留成 oracle（`_legacy*`），与候选唯一实现
// `extractJsonObject`（llm_output_guard）在同一组样本上**同时跑**，逐条分类，
// 再与本节写死的**期望分类表**对比 —— 任一侧实现漂了，红的就精确指到样本。
//
// 分类：
//   equal       两边语义等价（都抽到且 decode 后深等 / 都判无）
//   old_missed  旧实现没抽到、候选抽到了
//   differ      两边都抽到但内容/根类型不同（或一方 decode 不出）
//   regression  旧实现抽到且能 decode、候选返回 null
//
// ★ 对拍结论（2026-12-20 实测，22 样本）：
//   四族提取**不等价**，故只有「两处 `_extractJsonArray` 互为逐字节等价」这部分
//   被真合并（`json_parser_utils.extractJsonArraySpan`）；其余调用点**未切**。
//   差异清单与分类理由见 `.ai/reports/2026-12-20-Tier1-JSON与剥离归一-报批稿.md`。
//
// ★ 保留理由（勿删）：这是四族提取的唯一对照台。改任一提取器、或将来给
//   `extractJsonObject` 补「非 JSON 方括号校验 / 截断恢复」，都必须跑它并更新
//   期望表（更新期望表 ≡ 声明行为变更）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/json_parser_utils.dart'
    show extractJsonArraySpan;
import 'package:writingcoach/services/llm_output_guard.dart'
    show extractJsonObject;

// ── 旧实现 oracle（逐字复制，不是待投产代码）──────────────────

/// `progressive_diagnosis.extractJson`（:356）原文。未找到返回 `'{}'`。
String _legacyProgressiveExtractJson(String text) {
  final codeBlock = RegExp(
    r'```(?:json)?\s*\n?(\{[\s\S]*?\})\s*\n?```',
  ).firstMatch(text);
  if (codeBlock != null && codeBlock.groupCount >= 1) {
    return codeBlock.group(1)!;
  }
  var depth = 0;
  var start = -1;
  for (var i = 0; i < text.length; i++) {
    if (text[i] == '{') {
      if (depth == 0) start = i;
      depth++;
    } else if (text[i] == '}') {
      depth--;
      if (depth == 0 && start != -1) {
        return text.substring(start, i + 1);
      }
    }
  }
  return '{}';
}

/// `cross_piece_review._extractJsonObject`（:207）原文。
Map<String, Object?>? _legacyCrossPieceExtractJsonObject(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(text.substring(start, end + 1));
    return decoded is Map<String, Object?> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// `setting_assertion_extractor._extractJsonArray`（:118）原文（合并前）。
String? _legacySettingAssertionArray(String raw) {
  final start = raw.indexOf('[');
  final end = raw.lastIndexOf(']');
  if (start < 0 || end < 0 || end <= start) return null;
  return raw.substring(start, end + 1);
}

/// `verification_gate._extractJsonArray`（:264）原文（合并前）。
String? _legacyVerificationGateArray(String text) {
  final start = text.indexOf('[');
  final end = text.lastIndexOf(']');
  if (start < 0 || end <= start) return null;
  return text.substring(start, end + 1);
}

// ── 样本（22 条：既有畸形输入 + 手造边界）────────────────────────

final Map<String, String> _samples = {
  'plain_object': '{"syndromes":[],"confidence":0}',
  'prose_then_object': '先看这段诊断。\n{"syndromes":[{"id":"P001"}]}\n就这些。',
  'fence_json': '```json\n{"a":1}\n```',
  'fence_bare': '```\n{"a":1}\n```',
  'fence_with_prose': '说明：\n```json\n{"a":1}\n```\n以上。',
  'array_root': '[{"id":"P001"},{"id":"P002"}]',
  'array_in_prose': '结论如下：[{"id":"P001"}] 完毕。',
  'brace_in_string': '{"a":"}"}',
  'escaped_quote_in_string': '{"a":"say \\"hi\\""}',
  'fullwidth_quotes': '{"a":“中文引号”}',
  'two_objects': '{"a":1} 中间说明 {"b":2}',
  'two_arrays': '[1] 说明 [2]',
  'unclosed_object': '{"a":1',
  'unclosed_array': '[{"a":1}',
  'truncated_half':
      '{"syndromes":[{"id":"P001","name":"开篇无钩子","evidence":["第一段',
  'trailing_comma': '{"a":1,}',
  'bom_prefix': '\uFEFF{"a":1}',
  'no_json': '这段话里没有任何 JSON。',
  'empty': '',
  'marker_only': '[YS_DIAGNOSIS]',
  'nested_braces': '{"a":{"b":{"c":1}},"d":2}',
  'json_word_in_prose': '模型说 json 格式如下：{\n"a": 1\n}',
};

// ── 期望分类表（本次实测；更新即声明行为变更）──────────────────

const Map<String, String> _expectedProgressive = {
  'plain_object': 'equal',
  'prose_then_object': 'equal',
  'fence_json': 'equal',
  'fence_bare': 'equal',
  'fence_with_prose': 'equal',
  'array_root': 'differ',
  'array_in_prose': 'differ',
  'brace_in_string': 'differ',
  'escaped_quote_in_string': 'equal',
  'fullwidth_quotes': 'equal',
  'two_objects': 'equal',
  'two_arrays': 'old_missed',
  'unclosed_object': 'equal',
  'unclosed_array': 'regression',
  'truncated_half': 'equal',
  'trailing_comma': 'differ',
  'bom_prefix': 'equal',
  'no_json': 'equal',
  'empty': 'equal',
  'marker_only': 'old_missed',
  'nested_braces': 'equal',
  'json_word_in_prose': 'equal',
};

const Map<String, String> _expectedCrossPiece = {
  'plain_object': 'equal',
  'prose_then_object': 'equal',
  'fence_json': 'equal',
  'fence_bare': 'equal',
  'fence_with_prose': 'equal',
  'array_root': 'equal',
  'array_in_prose': 'regression',
  'brace_in_string': 'equal',
  'escaped_quote_in_string': 'equal',
  'fullwidth_quotes': 'equal',
  'two_objects': 'old_missed',
  'two_arrays': 'equal',
  'unclosed_object': 'equal',
  'unclosed_array': 'regression',
  'truncated_half': 'equal',
  'trailing_comma': 'old_missed',
  'bom_prefix': 'equal',
  'no_json': 'equal',
  'empty': 'equal',
  'marker_only': 'equal',
  'nested_braces': 'equal',
  'json_word_in_prose': 'equal',
};

/// 数组轴：只在「旧 span 实现抽到了数组」的样本上比较（其余样本旧判无，不分类）。
const Map<String, String> _expectedArrayAxis = {
  'plain_object': 'differ',
  'prose_then_object': 'differ',
  'array_root': 'equal',
  'array_in_prose': 'equal',
  'two_arrays': 'differ',
  'marker_only': 'equal',
};

void main() {
  group('B1 差分对拍：extractJsonObject（候选） vs 三套旧实现', () {
    test('① progressive.extractJson（对象语义）', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldRaw = _legacyProgressiveExtractJson(e.value);
        actual[e.key] = _classifyObject(
          oldMissing: oldRaw == '{}',
          oldRaw: oldRaw,
          neuRaw: extractJsonObject(e.value),
        );
      }
      _expectTable('progressive.extractJson', actual, _expectedProgressive);
    });

    test('② cross_piece_review._extractJsonObject（对象语义）', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldMap = _legacyCrossPieceExtractJsonObject(e.value);
        final neu = _tryDecodeMap(extractJsonObject(e.value));
        actual[e.key] = oldMap == null && neu == null
            ? 'equal'
            : oldMap != null && neu == null
            ? 'regression'
            : oldMap == null
            ? 'old_missed'
            : _deepEq(oldMap, neu)
            ? 'equal'
            : 'differ';
      }
      _expectTable('cross_piece', actual, _expectedCrossPiece);
    });

    test('③ 数组提取：合并体 ≡ 两处旧实现（逐字节，全样本）', () {
      for (final e in _samples.entries) {
        expect(
          extractJsonArraySpan(e.value),
          _legacyVerificationGateArray(e.value),
          reason: '样本「${e.key}」：合并体与 verification_gate 旧实现不等',
        );
        expect(
          extractJsonArraySpan(e.value),
          _legacySettingAssertionArray(e.value),
          reason: '样本「${e.key}」：合并体与 setting_assertion 旧实现不等',
        );
      }
    });

    test('④ 数组语义 vs 候选（只在旧实现抽到数组的样本上比较）', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldSpan = _legacyVerificationGateArray(e.value);
        if (oldSpan == null) continue; // 旧实现判无 ⇒ 不在此轴分类
        final neuSpan = extractJsonObject(e.value);
        actual[e.key] = oldSpan == neuSpan
            ? 'equal'
            : neuSpan == null
            ? 'differ'
            : _deepEq(_tryDecode(oldSpan), _tryDecode(neuSpan))
            ? 'equal'
            : 'differ';
      }
      _expectTable('数组轴', actual, _expectedArrayAxis);
    });

    test('样本数自检（≥22：防样本表被掏空造成假绿）', () {
      expect(_samples.length, greaterThanOrEqualTo(22));
    });
  });
}

void _expectTable(
  String label,
  Map<String, String> actual,
  Map<String, String> expected,
) {
  final diffs = <String>[];
  for (final k in expected.keys) {
    if (actual[k] != expected[k]) {
      diffs.add('$k：期望 ${expected[k]} / 实测 ${actual[k]}');
    }
  }
  expect(
    diffs,
    isEmpty,
    reason: '$label 分类表漂移（两侧任一方改行为都会在这里显形）：\n${diffs.join('\n')}',
  );
}

String _classifyObject({
  required bool oldMissing,
  required String oldRaw,
  required String? neuRaw,
}) {
  if (oldMissing && neuRaw == null) return 'equal';
  if (oldMissing) return 'old_missed';
  if (neuRaw == null) return 'regression';
  if (_deepEq(_tryDecode(oldRaw), _tryDecode(neuRaw))) return 'equal';
  return 'differ';
}

Object? _tryDecode(String s) {
  try {
    return jsonDecode(s);
  } catch (_) {
    return _Undecodable(s);
  }
}

Map<String, Object?>? _tryDecodeMap(String? s) {
  if (s == null) return null;
  final v = _tryDecode(s);
  return v is Map<String, Object?> ? v : null;
}

bool _deepEq(Object? a, Object? b) {
  if (a is _Undecodable || b is _Undecodable) {
    return a is _Undecodable && b is _Undecodable && a.raw == b.raw;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_deepEq(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

class _Undecodable {
  final String raw;
  const _Undecodable(this.raw);
}
