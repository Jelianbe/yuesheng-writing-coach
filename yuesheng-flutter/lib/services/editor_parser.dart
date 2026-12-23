// ─────────────────────────────────────────────────────────────
// Editor Observation Parser
// 复刻 yuesheng-android/src/services/editor-parser.ts
//
// 从文本中提取 [YS_EDITOR]...[/YS_EDITOR] 包裹的编辑观察 JSON。
// 纯函数，无副作用，不 throw。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/editor_validator.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/services/json_parser_utils.dart';

const String kEditorStart = '[YS_EDITOR]';
const String kEditorEnd = '[/YS_EDITOR]';

class EditorParseResult {
  final String displayContent;
  final EditorResult? observation;

  /// 有起始标记但无结束标记（多为 max_tokens 截断）→ true。
  ///
  /// 此时 JSON 尾部大概率不完整：本 parser 已尝试「截取到末尾再解析」，
  /// 解析成功也仅代表抢救出了一部分（供上层标记 truncated 上报归因）。
  final bool truncated;

  /// 未取出 observation 的原因（成功为 null）：
  /// no_marker（无起始标记）/ truncated（缺结束标记，含抢救失败）/
  /// json_invalid（JSON 畸形）/ schema_invalid（字段不合 schema）。
  final String? failureReason;

  const EditorParseResult({
    required this.displayContent,
    this.observation,
    this.truncated = false,
    this.failureReason,
  });
}

EditorParseResult parseEditorObservation(String rawText) {
  final startIndex = rawText.indexOf(kEditorStart);
  if (startIndex == -1) {
    return _fallbackWithoutMarker(rawText);
  }

  final displayContent = rawText.substring(0, startIndex).trimRight();
  return _parseEditorBody(
    rawText,
    displayContent,
    startIndex + kEditorStart.length,
  );
}

/// 兜底候选：一段可解析 JSON 文本 + 其在原文中的块区间（含 fence）。
typedef _FallbackCandidate = ({String jsonText, int blockStart, int blockEnd});

/// 无 [YS_EDITOR] 起始标记时的只读兜底：从 ```json fence 或裸 `{...}`
/// 抢救可通过 schema 校验的观察；任一环节失败仍归 `no_marker`，不伪造观察。
EditorParseResult _fallbackWithoutMarker(String rawText) {
  final candidate =
      _extractFenceCandidate(rawText) ?? _extractBareCandidate(rawText);
  if (candidate == null) {
    return _noMarker(rawText);
  }

  Object? parsed;
  try {
    parsed = parseJsonLenient(candidate.jsonText);
  } catch (_) {
    return _noMarker(rawText);
  }
  final validation = validateEditorSchema(parsed);
  if (!validation.valid || validation.data == null) {
    return _noMarker(rawText);
  }

  final displayContent = rawText
      .replaceRange(candidate.blockStart, candidate.blockEnd, '')
      .trim();
  return EditorParseResult(
    displayContent: displayContent,
    observation: validation.data,
    truncated: false,
  );
}

EditorParseResult _noMarker(String rawText) => EditorParseResult(
  displayContent: rawText,
  observation: null,
  failureReason: 'no_marker',
);

/// 提取 ```json ... ``` 代码块（无围栏则返回 null）。
_FallbackCandidate? _extractFenceCandidate(String rawText) {
  final match = RegExp(
    r'```(?:json)?[ \t]*\r?\n([\s\S]*?)\r?\n?```',
  ).firstMatch(rawText);
  if (match == null) return null;
  final jsonText = stripMarkdownFence(
    rawText.substring(match.start, match.end),
  );
  if (jsonText.isEmpty) return null;
  return (jsonText: jsonText, blockStart: match.start, blockEnd: match.end);
}

/// 提取首个裸 `{...}` 对象（花括号配对，感知字符串与转义）。
_FallbackCandidate? _extractBareCandidate(String rawText) {
  final open = rawText.indexOf('{');
  if (open == -1) return null;
  final close = _matchBraceClose(rawText, open);
  if (close == -1) return null;
  return (
    jsonText: rawText.substring(open, close + 1),
    blockStart: open,
    blockEnd: close + 1,
  );
}

/// 从 open 位置起做花括号配对，返回匹配的 `}` 下标；未闭合返回 -1。
int _matchBraceClose(String s, int open) {
  var depth = 0;
  var inString = false;
  var escaped = false;
  for (var i = open; i < s.length; i++) {
    final ch = s[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (ch == r'\') {
        escaped = true;
      } else if (ch == '"') {
        inString = false;
      }
      continue;
    }
    if (ch == '"') {
      inString = true;
    } else if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

/// 解析 [YS_EDITOR] 块体（R-019 拆出：parseEditorObservation）。
///
/// ADR-C88 观测增强（P1-1）：缺结束标记不再直接判死——截取到末尾再解析，
/// 抢救被 max_tokens 截断但仍可解析的 JSON；抢救失败也带 truncated 上报，
/// 使上层能把「被截断」与「模型没输出」分开。
EditorParseResult _parseEditorBody(
  String rawText,
  String displayContent,
  int bodyStart,
) {
  final endIndex = rawText.indexOf(kEditorEnd, bodyStart);
  final truncated = endIndex == -1;
  final bodyEnd = truncated ? rawText.length : endIndex;
  final jsonStr = stripMarkdownFence(
    rawText.substring(bodyStart, bodyEnd).trim(),
  );

  Object? parsed;
  try {
    parsed = parseJsonLenient(jsonStr);
  } catch (_) {
    return EditorParseResult(
      displayContent: displayContent,
      observation: null,
      truncated: truncated,
      failureReason: truncated ? 'truncated' : 'json_invalid',
    );
  }

  final validation = validateEditorSchema(parsed);
  if (!validation.valid || validation.data == null) {
    return EditorParseResult(
      displayContent: displayContent,
      observation: null,
      truncated: truncated,
      failureReason: truncated ? 'truncated' : 'schema_invalid',
    );
  }

  return EditorParseResult(
    displayContent: displayContent,
    observation: validation.data,
    truncated: truncated,
  );
}

int getEditorPendingMarkerPrefix(String fullContent) {
  const marker = kEditorStart;
  for (int len = marker.length - 1; len > 0; len--) {
    if (fullContent.endsWith(marker.substring(0, len))) {
      return len;
    }
  }
  return 0;
}
