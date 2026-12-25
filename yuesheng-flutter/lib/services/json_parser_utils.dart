// ─────────────────────────────────────────────────────────────
// JSON 解析容错工具
// 复刻 yuesheng-android/src/services/json-parser-utils.ts
//
// 设计:
// - 零开销路径：原生 jsonDecode 成功时直接返回
// - 容错路径：原生解析失败 + 含中文引号 → 替换后重试
// - 不可容错路径：原生解析失败 + 无中文引号 → 抛出原始异常
//
// 不做的事:
// - 不处理中文逗号/冒号
// - 不做 markdown 代码块标记容错（由各 parser 自行处理）
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'outline_parser.dart' show repairTruncatedJson;

/// 容错 JSON 解析
///
/// 复刻 parseJsonLenient
Object? parseJsonLenient(String jsonStr) {
  try {
    return jsonDecode(jsonStr);
  } catch (originalError) {
    // 容错：LLM 偶发输出中文引号（U+201C 左双引号 / U+201D 右双引号）
    final fixed = jsonStr.replaceAll('\u201C', '"').replaceAll('\u201D', '"');
    if (fixed != jsonStr) {
      try {
        return jsonDecode(fixed);
      } catch (_) {
        // 落回下面「字符串内裸引号」修复
      }
    }
    // 容错②：LLM 在字符串值里直接写未转义的 `"`（真机实测 teacherStream
    //   `FormatException: Unexpected character (at line 3, character 86)`——
    //   模型把学员原句 `"原样记下来…"` 原样嵌进 JSON 字符串）。
    //   这一层若不做，teacher 建议卡整块被丢弃 ⇒ 练习入口消失 ⇒ 链断在关5。
    final repaired = repairUnescapedInnerQuotes(fixed);
    if (repaired == null) rethrow;
    return jsonDecode(repaired);
  }
}

/// 修复 JSON **字符串值内**未转义的 `"` / 裸换行（修不了 ⇒ null，调用方照旧报错）。
///
/// 判据：字符串内遇到 `"` 时向后跳过空白看下一个字符——是 `:` `,` `}` `]` 或
/// 文末才算真闭合；否则视为内容里的裸引号，转义成 `\"`。裸换行/制表符同样转义。
String? repairUnescapedInnerQuotes(String s) {
  final buf = StringBuffer();
  var inString = false;
  var escape = false;
  var changed = false;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (!inString) {
      if (ch == '"') inString = true;
      buf.write(ch);
      continue;
    }
    if (escape) {
      escape = false;
      buf.write(ch);
      continue;
    }
    if (ch == r'\') {
      escape = true;
      buf.write(ch);
      continue;
    }
    if (ch == '\n') {
      buf.write(r'\n');
      changed = true;
      continue;
    }
    if (ch == '\r') {
      changed = true;
      continue;
    }
    if (ch == '\t') {
      buf.write(r'\t');
      changed = true;
      continue;
    }
    if (ch == '"') {
      var j = i + 1;
      while (j < s.length) {
        final n = s[j];
        if (n == ' ' || n == '\t' || n == '\n' || n == '\r') {
          j++;
          continue;
        }
        break;
      }
      final next = j < s.length ? s[j] : '';
      final closes =
          next.isEmpty ||
          next == ':' ||
          next == ',' ||
          next == '}' ||
          next == ']';
      if (closes) {
        inString = false;
        buf.write(ch);
      } else {
        buf.write(r'\"');
        changed = true;
      }
      continue;
    }
    buf.write(ch);
  }
  return changed ? buf.toString() : null;
}

/// 数组语义适配：取 JSON 里的**数组**候选文本；抽不出 ⇒ null。
///
/// T-20261220-05 切换：旧的「首个 `[` 到末个 `]`」已并入统一扫描核——
///   · 根是数组 ⇒ 交给 `extractFirstJsonSpan`（字符串感知 + 尾逗号）；
///   · 根是对象 ⇒ 退到对象内第一个数组（旧实现能容错的「对象里包着数组」不丢）；
///   · 抽出的必须真能解成 JSON（正文里的 `[YS_…]` 不再当成候选）。
///
/// **不启用截断补全**（`allowRepair: false`）—— 这是**设计选择，不是待修缺陷**
/// （舰长 2026-12-20 裁定）：数组消费方（`setting_assertion_extractor` /
/// `verification_gate`）的既有契约把「没有闭合方括号」定义为「抽取失败、不取半条清单」。
/// 理由：**从截断点往后补齐，等于造出模型没写过的条目**；而设定断言的用途是判矛盾，
/// 假断言比没断言坏得多——它会报出根本不存在的「设定冲突」。宁可整批丢弃。
/// 该契约由 `setting_assertion_extractor_test #4` 钉住。
///
/// ★ 方向禁令：将来若要回收，**只能是「前缀回收」**——丢弃残缺尾元素、保留其前
/// 已完整的对象；**禁止向尾部补 `}` 或补引号**（那是编造，前缀回收只是少要）。
/// 触发条件：真实读数里出现「截断数组导致归章/断言缺失」的实例再谈，现在没有证据。
String? extractJsonArraySpan(String raw) {
  final span = extractFirstJsonSpan(raw, allowRepair: false);
  if (span == null) return null;
  if (span.startsWith('[')) return span;
  final start = span.indexOf('[');
  if (start < 0) return null;
  final end = _matchingEnd(span, start);
  if (end < 0) return null;
  final candidate = _stripTrailingComma(span.substring(start, end + 1));
  return _decodesToValue(candidate) ? candidate : null;
}

/// 从 LLM 输出抽取**第一个顶层 JSON 值**（对象或数组）的原始文本。
/// 抽不出、或抽出的东西不是合法 JSON（如正文里的 `[YS_DIAGNOSIS]`）⇒ null。
///
/// 这是 `lib/` 内 JSON 提取的唯一实现（T-20261220-05 归一）：
///   · 字符串感知：字符串内的 `{}[]` 与 `\"` 转义不参与配对；
///   · 围栏优先：` ```json ` / 任意语言标签块内的候选优先；
///   · 根为数组就返回**完整数组**（不再截成内层对象）；
///   · 尾逗号清理；全角引号归一后能解也算命中（返回归一后的文本）；
///   · 截断（括号不配对）走 `outline_parser.repairTruncatedJson` 补全，
///     **不另写恢复实现**；仍解不出 ⇒ null。
/// [requireDecodable] = false 时，解不出的候选也原样返回（调用方自己分辨
/// 「压根没有 JSON」与「有坐标但格式坏」两种失败——如 progressive 的
/// `chunk_json_invalid` / `notes_missing` 两码分流）；默认 true = 只给能解的。
String? extractFirstJsonSpan(
  String raw, {
  bool requireDecodable = true,
  bool allowRepair = true,
}) {
  // 1. 代码块围栏优先（json / 任意语言标签）
  final fence = RegExp(
    r'```[a-zA-Z0-9_]*\s*\n?([\[{][\s\S]*?[\]}])\s*\n?```',
  ).firstMatch(raw);
  if (fence != null) {
    final candidate = fence.group(1);
    if (candidate != null) {
      final ok = _acceptJson(candidate, allowRepair: allowRepair);
      if (ok != null) return ok;
      if (!requireDecodable) return _stripTrailingComma(candidate);
    }
  }

  // 2. 首个 { 或 [ 起，字符串感知配对；配对不到尾部 ⇒ 截断，尾巴全交恢复层
  final start = _firstJsonStart(raw);
  if (start == -1) return null;
  final end = _matchingEnd(raw, start);
  final candidate = end == -1
      ? raw.substring(start)
      : raw.substring(start, end + 1);
  final ok = _acceptJson(candidate, allowRepair: allowRepair);
  if (ok != null) return ok;
  return requireDecodable ? null : _stripTrailingComma(candidate);
}

/// 从 LLM 输出抽取第一个顶层 JSON **对象**并解码（Map 语义消费者用）。
/// 根为数组时取数组内第一个对象（沿用既有行为）；解不出 ⇒ null。
Map<String, Object?>? decodeFirstJsonMap(String raw) {
  final start = _firstJsonStart(raw);
  if (start == -1) return null;
  // 数组根 / 畸形起点：逐个找 { 起配对，能解成对象就用
  var cursor = start;
  while (cursor != -1 && cursor < raw.length) {
    final objStart = _indexOfCharFrom(raw, '{', cursor);
    if (objStart == -1) return null;
    final objEnd = _matchingEnd(raw, objStart);
    final candidate = objEnd == -1
        ? raw.substring(objStart)
        : raw.substring(objStart, objEnd + 1);
    final direct = _acceptMap(candidate);
    if (direct != null) return direct;
    final repaired = repairTruncatedJson(candidate);
    if (repaired != null) {
      final rec = _acceptMap(repaired);
      if (rec != null) return rec;
    }
    if (objEnd == -1) return null;
    cursor = objEnd + 1;
  }
  return null;
}

int _indexOfCharFrom(String s, String ch, int from) {
  for (var i = from; i < s.length; i++) {
    if (s[i] == ch) return i;
  }
  return -1;
}

/// 候选能解 ⇒ 返回可解文本（必要时为全角引号归一后的文本）；否则 null
String? _acceptJson(String candidate, {required bool allowRepair}) {
  final trimmed = _stripTrailingComma(candidate);
  final direct = _tryAcceptJson(trimmed);
  if (direct != null) return direct;
  if (!allowRepair) return null;
  final repaired = repairTruncatedJson(trimmed);
  return repaired == null ? null : _tryAcceptJson(repaired);
}

Map<String, Object?>? _acceptMap(String candidate) {
  final direct = _tryDecodeMap(_stripTrailingComma(candidate));
  if (direct != null) return direct;
  return null;
}

String? _tryAcceptJson(String s) {
  if (_decodesToValue(s)) return s;
  final fixed = s.replaceAll('\u201C', '"').replaceAll('\u201D', '"');
  if (fixed != s && _decodesToValue(fixed)) return fixed;
  return null;
}

bool _decodesToValue(String s) {
  try {
    final v = jsonDecode(s);
    return v is Map || v is List;
  } catch (_) {
    return false;
  }
}

Map<String, Object?>? _tryDecodeMap(String s) {
  for (final candidate in [
    s,
    s.replaceAll('\u201C', '"').replaceAll('\u201D', '"'),
  ]) {
    try {
      final v = jsonDecode(candidate);
      if (v is Map<String, Object?>) return v;
      if (v is Map) return v.cast<String, Object?>();
    } catch (_) {
      // 换下一个候选
    }
  }
  return null;
}

/// 首个 JSON 起点（`{` 或 `[`，字符串感知）
int _firstJsonStart(String s) {
  var inString = false;
  var escape = false;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (ch == r'\') {
        escape = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == '{' || ch == '[') {
      return i;
    }
  }
  return -1;
}

/// 从 [start]（必须是 `{` 或 `[`）找匹配的结束下标；字符串内括号不计
int _matchingEnd(String s, int start) {
  final open = s[start];
  final close = open == '{' ? '}' : ']';
  var depth = 0;
  var inString = false;
  var escape = false;
  for (var i = start; i < s.length; i++) {
    final ch = s[i];
    if (inString) {
      if (escape) {
        escape = false;
      } else if (ch == r'\') {
        escape = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == open) {
      depth++;
    } else if (ch == close) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

/// 剥尾逗号（对象/数组最后一个元素后的逗号，JSON5 常见）
String _stripTrailingComma(String s) {
  final trimmed = s.trim();
  if (trimmed.length < 2) return trimmed;
  final beforeClose = trimmed[trimmed.length - 2];
  if (beforeClose == ',') {
    return trimmed.substring(0, trimmed.length - 2) +
        trimmed[trimmed.length - 1];
  }
  return trimmed;
}

/// 去除 markdown 代码块标记（```json ... ``` 或 ``` ... ```）
///
/// 复刻 editor-parser.ts / reviewer-parser.ts 中的去 fence 逻辑
String stripMarkdownFence(String s) {
  final startIdx = s.indexOf(RegExp(r'^```(?:json)?\s*', multiLine: false));
  String result = s;
  if (startIdx == 0) {
    final firstNl = s.indexOf('\n');
    if (firstNl != -1) {
      result = s.substring(firstNl + 1);
    } else {
      result = s.replaceFirst(RegExp(r'^```(?:json)?\s*'), '');
    }
  }
  // 去尾部 ```
  final endMatch = RegExp(r'\n?\s*```\s*$').firstMatch(result);
  if (endMatch != null) {
    result = result.substring(0, endMatch.start);
  }
  return result.trim();
}
