// ─────────────────────────────────────────────────────────────
// json_extract_diff_test — JSON 提取归一的**差分对拍**（T-20261220-04 B1 / 05 归一）
//
// 做法：把三套旧提取逐套留成 oracle（`_legacy*`），与**当前 lib 实现**在同一组
// 样本上同时跑，逐条分类，再与本节写死的**期望分类表**对比 —— 任一侧实现漂了，
// 红的就精确指到样本。
//
// 分类：
//   equal       两边语义等价（都抽到且 decode 后深等 / 都判无）
//   old_missed  旧实现没抽到、新实现抽到了
//   differ      两边都抽到但内容/根类型不同（或一方 decode 不出）
//   regression  旧实现抽到且能 decode、新实现返回 null
//
// ★ 切换准入判据（舰长 2026-12-20 裁定）：三张表 `regression` 必须**归零**。
//   `old_missed` 允许存在，但每一条都要在
//   `.ai/reports/2026-12-20-Tier1-JSON与剥离归一-报批稿.md` 里登记为「本批有意改进」
//   并说明为什么是改进而不是行为漂移。
//
// ★ 保留理由（勿删）：这是三族提取的唯一对照台。**改期望分类表 ≡ 声明行为变更**，
//   不许把分类表改成「实测是什么就写什么」来当修 bug 用。
//
// ★ ① 轴的口径（2026-12-20 修完）：`progressive_diagnosis.extractJson` 走
//   `extractFirstJsonSpan(requireDecodable: false)` —— 它保留「有坐标但格式坏」
//   也要返回候选的义务，好让下游把 `chunk_json_invalid`（有坐标、格式坏）与
//   `notes_missing`（压根没坐标）两码分开记；候选 `extractJsonObject` 仍严格要求
//   能解，两条 API 的差别就是这一次参数，不是两套实现。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/json_parser_utils.dart'
    show decodeFirstJsonMap, extractJsonArraySpan;
import 'package:writingcoach/services/progressive_diagnosis.dart'
    show extractJson;

// ── 旧实现 oracle（逐字复制，不是待投产代码）──────────────────

/// `progressive_diagnosis.extractJson`（:356）旧版原文。未找到返回 `'{}'`。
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

/// `cross_piece_review._extractJsonObject`（:207）旧版原文（`{` … `lastIndexOf('}')`）。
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

/// `setting_assertion_extractor._extractJsonArray`（:118）旧版原文（合并前）。
String? _legacySettingAssertionArray(String raw) {
  final start = raw.indexOf('[');
  final end = raw.lastIndexOf(']');
  if (start < 0 || end < 0 || end <= start) return null;
  return raw.substring(start, end + 1);
}

/// `verification_gate._extractJsonArray`（:264）旧版原文（合并前）。
String? _legacyVerificationGateArray(String text) {
  final start = text.indexOf('[');
  final end = text.lastIndexOf(']');
  if (start < 0 || end <= start) return null;
  return text.substring(start, end + 1);
}

// ── 样本（30 条：既有畸形输入 + 舰长点名的十类形态 + 手造边界）──

final Map<String, String> _samples = {
  'plain_object': '{"syndromes":[],"confidence":0}',
  'prose_then_object': '先看这段诊断。\n{"syndromes":[{"id":"P001"}]}\n就这些。',
  'fence_json': '```json\n{"a":1}\n```',
  'fence_bare': '```\n{"a":1}\n```',
  'fence_with_prose': '说明：\n```json\n{"a":1}\n```\n以上。',
  'fence_array': '```json\n[{"id":"P001"}]\n```',
  'array_root': '[{"id":"P001"},{"id":"P002"}]',
  'root_array_three': '[{"id":"P001"},{"id":"P002"},{"id":"P003"}]',
  'array_in_prose': '结论如下：[{"id":"P001"}] 完毕。',
  'array_of_arrays': '[[1,2],[3,4]]',
  'brace_in_string': '{"a":"}"}',
  'escaped_quote_in_string': '{"a":"say \\"hi\\""}',
  'fullwidth_quotes': '{"a":“中文引号”}',
  'two_objects': '{"a":1} 中间说明 {"b":2}',
  'cross_chunk_pair':
      '{"verdicts":[{"id":"P001","verdict":"维持"}]}\n\n——第二段——\n'
      '{"verdicts":[{"id":"P002","verdict":"撤回"}]}',
  'two_arrays': '[1] 说明 [2]',
  'unclosed_object': '{"a":1',
  'unclosed_array': '[{"a":1}',
  'truncated_half':
      '{"syndromes":[{"id":"P001","name":"开篇无钩子","evidence":["第一段',
  'truncated_in_string': '{"a":"未闭合',
  'trailing_comma': '{"a":1,}',
  'trailing_comma_array': '[{"a":1},]',
  'bom_prefix': '\uFEFF{"a":1}',
  'crlf_object': '{"a":1}\r\n\r\n以上。',
  'no_json': '这段话里没有任何 JSON。',
  'empty': '',
  'marker_only': '[YS_DIAGNOSIS]',
  'marker_word_in_prose': '正文里提到 [YS_FACT] 和 [/YS_DIAGNOSIS]，都不是 JSON。',
  'nested_braces': '{"a":{"b":{"c":1}},"d":2}',
  'json_word_in_prose': '模型说 json 格式如下：{\n"a": 1\n}',
};

// ── 期望分类表（2026-12-20 归一后实测；更新即声明行为变更）────────

/// ① progressive.extractJson（对象语义，`'{}'` = 未找到）
const Map<String, String> _expectedProgressive = {
  'plain_object': 'equal',
  'prose_then_object': 'equal',
  'fence_json': 'equal',
  'fence_bare': 'equal',
  'fence_with_prose': 'equal',
  'fence_array': 'differ',
  'array_root': 'differ',
  'root_array_three': 'differ',
  'array_in_prose': 'differ',
  'array_of_arrays': 'old_missed',
  'brace_in_string': 'differ',
  'escaped_quote_in_string': 'equal',
  'fullwidth_quotes': 'differ',
  'two_objects': 'equal',
  'cross_chunk_pair': 'equal',
  'two_arrays': 'old_missed',
  'unclosed_object': 'old_missed',
  'unclosed_array': 'differ',
  'truncated_half': 'old_missed',
  'truncated_in_string': 'old_missed',
  'trailing_comma': 'differ',
  'trailing_comma_array': 'differ',
  'bom_prefix': 'equal',
  'crlf_object': 'equal',
  'no_json': 'equal',
  'empty': 'equal',
  'marker_only': 'old_missed',
  'marker_word_in_prose': 'old_missed',
  'nested_braces': 'equal',
  'json_word_in_prose': 'equal',
};

/// ② cross_piece（对象语义，Map 解码）
const Map<String, String> _expectedCrossPiece = {
  'plain_object': 'equal',
  'prose_then_object': 'equal',
  'fence_json': 'equal',
  'fence_bare': 'equal',
  'fence_with_prose': 'equal',
  'fence_array': 'equal',
  'array_root': 'old_missed',
  'root_array_three': 'old_missed',
  'array_in_prose': 'equal',
  'array_of_arrays': 'equal',
  'brace_in_string': 'equal',
  'escaped_quote_in_string': 'equal',
  'fullwidth_quotes': 'old_missed',
  'two_objects': 'old_missed',
  'cross_chunk_pair': 'old_missed',
  'two_arrays': 'equal',
  'unclosed_object': 'old_missed',
  'unclosed_array': 'equal',
  'truncated_half': 'old_missed',
  'truncated_in_string': 'old_missed',
  'trailing_comma': 'old_missed',
  'trailing_comma_array': 'equal',
  'bom_prefix': 'equal',
  'crlf_object': 'equal',
  'no_json': 'equal',
  'empty': 'equal',
  'marker_only': 'equal',
  'marker_word_in_prose': 'equal',
  'nested_braces': 'equal',
  'json_word_in_prose': 'equal',
};

/// ③ 数组轴（`extractJsonArraySpan` vs 两处旧 span 实现）
const Map<String, String> _expectedArrayAxis = {
  'plain_object': 'equal',
  'prose_then_object': 'equal',
  'fence_json': 'equal',
  'fence_bare': 'equal',
  'fence_with_prose': 'equal',
  'fence_array': 'equal',
  'array_root': 'equal',
  'root_array_three': 'equal',
  'array_in_prose': 'equal',
  'array_of_arrays': 'equal',
  'brace_in_string': 'equal',
  'escaped_quote_in_string': 'equal',
  'fullwidth_quotes': 'equal',
  'two_objects': 'equal',
  'cross_chunk_pair': 'old_missed',
  'two_arrays': 'old_missed',
  'unclosed_object': 'equal',
  'unclosed_array': 'equal',
  'truncated_half': 'equal',
  'truncated_in_string': 'equal',
  'trailing_comma': 'equal',
  'trailing_comma_array': 'old_missed',
  'bom_prefix': 'equal',
  'crlf_object': 'equal',
  'no_json': 'equal',
  'empty': 'equal',
  'marker_only': 'equal',
  'marker_word_in_prose': 'equal',
  'nested_braces': 'equal',
  'json_word_in_prose': 'equal',
};

void main() {
  group('JSON 提取差分对拍：（当前实现） vs 三套旧实现', () {
    test('① progressive.extractJson（对象语义 + `{}` 哨兵）', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldRaw = _legacyProgressiveExtractJson(e.value);
        actual[e.key] = _classifyObject(
          oldMissing: oldRaw == '{}',
          oldRaw: oldRaw,
          neuRaw: extractJson(e.value),
          neuEmpty: extractJson(e.value) == '{}',
        );
      }
      _expectTable('progressive.extractJson', actual, _expectedProgressive);
    });

    test('② cross_piece（对象语义：Map 解码）', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldMap = _legacyCrossPieceExtractJsonObject(e.value);
        final neu = decodeFirstJsonMap(e.value);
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

    test('③ 数组轴：extractJsonArraySpan vs 两处旧 span 实现', () {
      final actual = <String, String>{};
      for (final e in _samples.entries) {
        final oldSpan = _legacyVerificationGateArray(e.value);
        final oldSpan2 = _legacySettingAssertionArray(e.value);
        expect(
          oldSpan2,
          oldSpan,
          reason: '样本「${e.key}」：两处旧 span 实现本来就不等，先修 oracle',
        );
        actual[e.key] = _classifySpan(
          oldSpan: oldSpan,
          neuSpan: extractJsonArraySpan(e.value),
        );
      }
      _expectTable('数组轴', actual, _expectedArrayAxis);
    });

    test('元断言：每条样本在三张表里都有期望分类（不许漏行）', () {
      for (final k in _samples.keys) {
        expect(
          _expectedProgressive.containsKey(k),
          isTrue,
          reason: 'progressive 表缺 $k',
        );
        expect(
          _expectedCrossPiece.containsKey(k),
          isTrue,
          reason: 'cross_piece 表缺 $k',
        );
        expect(_expectedArrayAxis.containsKey(k), isTrue, reason: '数组轴表缺 $k');
      }
    });

    test('元断言：样本数 ≥30（防样本表被掏空造成假绿）', () {
      expect(_samples.length, greaterThanOrEqualTo(30));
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

/// 数组轴同一套**产品级**分类：能不能解出可用 JSON 才是判据，抽到但解不出
/// 与「没抽到」等价（`marker_only` 这类正是 ③ 要修掉的「看起来抽到了」）。
String _classifySpan({required String? oldSpan, required String? neuSpan}) {
  final oldOk = oldSpan != null && _decodable(oldSpan);
  final neuOk = neuSpan != null && _decodable(neuSpan);
  if (!oldOk && !neuOk) return 'equal';
  if (!oldOk) return 'old_missed';
  if (!neuOk) return 'regression';
  return _deepEq(_tryDecode(oldSpan!), _tryDecode(neuSpan!))
      ? 'equal'
      : 'differ';
}

bool _decodable(String s) => _tryDecode(s) is! _Undecodable;

String _classifyObject({
  required bool oldMissing,
  required String oldRaw,
  required String? neuRaw,
  required bool neuEmpty,
}) {
  if (oldMissing && neuEmpty) return 'equal';
  if (oldMissing) return 'old_missed';
  if (neuEmpty) return 'regression';
  if (_deepEq(_tryDecode(oldRaw), _tryDecode(neuRaw!))) return 'equal';
  return 'differ';
}

Object? _tryDecode(String s) {
  try {
    return jsonDecode(s);
  } catch (_) {
    return _Undecodable(s);
  }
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
