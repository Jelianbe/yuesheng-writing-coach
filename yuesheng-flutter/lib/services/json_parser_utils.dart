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

/// 容错 JSON 解析
///
/// 复刻 parseJsonLenient
Object? parseJsonLenient(String jsonStr) {
  try {
    return jsonDecode(jsonStr);
  } catch (originalError) {
    // 容错：LLM 偶发输出中文引号（U+201C 左双引号 / U+201D 右双引号）
    final fixed = jsonStr.replaceAll('\u201C', '"').replaceAll('\u201D', '"');
    if (fixed == jsonStr) {
      // 没有中文引号可替换，无法容错
      rethrow;
    }
    return jsonDecode(fixed);
  }
}

/// 取首个 `[` 到末个 `]` 的整段子串（模型常包代码围栏或加一句前言）。
/// 抽不出 ⇒ null。**不校验括号平衡、不做启发式**——极端形态（两段数组 / 括号
/// 在字符串里）会给出不合法 JSON，由调用方 decode 失败兜底。
///
/// T-20261220-04 B1：本函数是 `setting_assertion_extractor._extractJsonArray`（:118）
/// 与 `verification_gate._extractJsonArray`（:264）的**逐字节等价合并体**
/// （两处原名实现只差一个冗余的 `end < 0` 判断，语义相同）。
/// 与 `llm_output_guard.extractJsonObject` 的组合关系见
/// `test/services/json_extract_diff_test.dart` 的差分对拍表 —— 那一套**不等价**
/// （字符串感知括号平衡 / 围栏标签 / trailing comma 处理），故本函数不并进它。
String? extractJsonArraySpan(String raw) {
  final start = raw.indexOf('[');
  final end = raw.lastIndexOf(']');
  if (start < 0 || end <= start) return null;
  return raw.substring(start, end + 1);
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
