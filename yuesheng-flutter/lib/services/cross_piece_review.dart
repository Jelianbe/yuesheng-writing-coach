// ─────────────────────────────────────────────────────────────
// cross_piece_review — 跨片复核（`T-20261211 队列6`）
//
// 病灶：诊断把整章切成片（P001–P034 按片指认），片内例外规则要求「指认本窗内
// 句子」，是**片内自洽**的刻意设计；片合成整章时，同一现象可能在 A 片算问题、
// 在 B 片算例外，而没有任何一层看整章。
//
// 做法（与「重跑全章」严格区分）：
//   · **只回传已判为问题的项**（症候 + 引文 + 维度），不要求模型重新扫描全章；
//   · 每章 **+1 次调用**，输入 = 整章正文 + 问题清单，输出 = 每条「维持 / 撤回」；
//   · 复核结果只做两件事：给撤回项打标（供上层决定是否上屏）、把条数写进日志。
//
// 不做的事（写在这里防以后又滑回去）：
//   · 不产新的症候（新问题必须走诊断主链，不是复核的产出）；
//   · 不改引文（复核只判「这条还成立吗」，引文真伪由 `quote_verifier` 管）；
//   · 不判「结论↔证据支撑」（那是队列5 `support_verdict` 的事）。
//
// 本文件是纯函数（prompt 构造 + 响应解析 + 计数），不发起网络请求；
// 真模型读数由 `tool/cross_piece_review_probe.dart` 跑（离线探针，不进产品链）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

/// 待复核的一条问题（由诊断结果映射而来，字段与 `Syndrome` 同域）。
class ReviewItem {
  const ReviewItem({
    required this.id,
    required this.phenomenon,
    this.dimensionName = '',
    this.evidence = const [],
    this.severity = '',
  });

  /// 稳定标识（症候 id + 序号）；解析时按它回填，不用位置对齐。
  final String id;
  final String phenomenon;
  final String dimensionName;
  final List<String> evidence;
  final String severity;

  Map<String, Object?> toJson() => {
    'id': id,
    'dimension': dimensionName,
    'severity': severity,
    'phenomenon': phenomenon,
    'evidence': evidence,
  };
}

/// 单条复核结论。
enum ReviewDecision {
  /// 全章范围内仍成立（也含模型判了但没给理由的情况——判了就认判）。
  kept,

  /// 全章范围内不成立（他处已有铺垫/处理，或原文并不支持）。
  withdrawn,

  /// 模型没给这条的结论 / 给了无法识别的话。**不许默认当维持**（缺失即伪造）。
  unjudged,
}

class ReviewVerdict {
  const ReviewVerdict({
    required this.id,
    required this.decision,
    this.reason = '',
  });

  final String id;
  final ReviewDecision decision;
  final String reason;
}

/// 一次复核的汇总（上屏层只读 `withdrawnIds`；其余进日志）。
class CrossPieceReviewOutcome {
  const CrossPieceReviewOutcome({
    required this.verdicts,
    required this.kept,
    required this.withdrawn,
    required this.unjudged,
  });

  final List<ReviewVerdict> verdicts;
  final int kept;
  final int withdrawn;
  final int unjudged;

  List<String> get withdrawnIds => [
    for (final v in verdicts)
      if (v.decision == ReviewDecision.withdrawn) v.id,
  ];

  /// 日志口径（`xreview n=6 kept=4 withdrawn=2 unjudged=0`）。
  String get summary =>
      'xreview n=${verdicts.length} kept=$kept withdrawn=$withdrawn '
      'unjudged=$unjudged';
}

/// 复核提示词的固定骨架（system 段恒定，便于按指纹归因）。
const String kCrossPieceReviewSystem = '''
你是网文编辑的复核助手。上游诊断已把本章切成若干片分别阅读，并据此判出了若干问题。
现在请你通读**整章**，只核对这几条问题：它们在整个本章范围内是否仍然成立。

判「撤回」只有两种情况：
1. 该现象在本章其他地方已有铺垫、已有对应处理，孤立看的那一段并不构成问题；
2. 给出的引文与所描述的现象对不上（引文说的不是这件事）。

其余情况一律判「维持」。不要新增问题，不要改写引文，不要评价文笔好坏。
每条理由不超过 30 字，必须落在本章正文里的具体位置或具体处理上。

只输出一个 JSON 对象，不要任何解释性前后缀：
{"verdicts":[{"id":"<问题 id>","verdict":"维持|撤回","reason":"<30 字内>"}]}
每条问题都必须出现在 verdicts 里，id 原样抄回。''';

/// 构造复核请求的用户段（整章正文 + 问题清单）。
///
/// [chapterText] 传整章原文（不是被截断的片段）；[items] 为空时返回 null
/// —— **没有可复核项就不该发这一次调用**（省的是真钱）。
String? buildCrossPieceReviewUser({
  required String chapterTitle,
  required String chapterText,
  required List<ReviewItem> items,
}) {
  if (items.isEmpty) return null;
  final body = chapterText.trim();
  if (body.isEmpty) return null;
  final lines = StringBuffer()
    ..writeln('【章】$chapterTitle')
    ..writeln('【正文】')
    ..writeln(body)
    ..writeln('【待复核的问题】');
  for (final item in items) {
    lines.write('- id=${item.id}');
    if (item.dimensionName.isNotEmpty) lines.write(' 维度=${item.dimensionName}');
    if (item.severity.isNotEmpty) lines.write(' 严重度=${item.severity}');
    lines.writeln();
    lines.writeln('  现象：${item.phenomenon}');
    if (item.evidence.isNotEmpty) {
      lines.writeln('  引文：${item.evidence.map((e) => '「$e」').join('、')}');
    }
  }
  return lines.toString();
}

/// 解析复核响应。
///
/// 口径（三条都是硬规矩）：
///   · 未知 id 丢弃（模型编出来的项不许混进上屏清单）；
///   · 清单里没被模型回话的 id 记 `unjudged`（**不默认维持**）；
///   · 整段不是 JSON / `verdicts` 不是数组 ⇒ 全部 `unjudged`，不猜。
CrossPieceReviewOutcome parseCrossPieceReview(
  String raw, {
  required List<String> expectedIds,
}) {
  final verdicts = <String, ReviewVerdict>{};
  final json = _extractJsonObject(raw);
  final list = json?['verdicts'];
  if (list is List) {
    for (final entry in list) {
      if (entry is! Map) continue;
      final id = entry['id']?.toString().trim();
      if (id == null || !expectedIds.contains(id)) continue;
      final decision = _decisionOf(entry['verdict']?.toString() ?? '');
      final reason = entry['reason']?.toString().trim() ?? '';
      if (decision == null) continue;
      verdicts[id] = ReviewVerdict(id: id, decision: decision, reason: reason);
    }
  }
  final ordered = <ReviewVerdict>[
    for (final id in expectedIds)
      verdicts[id] ?? ReviewVerdict(id: id, decision: ReviewDecision.unjudged),
  ];
  var kept = 0;
  var withdrawn = 0;
  var unjudged = 0;
  for (final v in ordered) {
    switch (v.decision) {
      case ReviewDecision.kept:
        kept++;
      case ReviewDecision.withdrawn:
        withdrawn++;
      case ReviewDecision.unjudged:
        unjudged++;
    }
  }
  return CrossPieceReviewOutcome(
    verdicts: ordered,
    kept: kept,
    withdrawn: withdrawn,
    unjudged: unjudged,
  );
}

ReviewDecision? _decisionOf(String value) {
  final v = value.trim();
  if (v.isEmpty) return null;
  if (v.contains('维持') || v.toLowerCase() == 'keep') return ReviewDecision.kept;
  if (v.contains('撤回') || v.toLowerCase() == 'withdraw') {
    return ReviewDecision.withdrawn;
  }
  return null;
}

/// 从模型输出里抠出 JSON 对象（容忍 ```json 围栏与前后缀说明）。
///
/// 解析失败一律返回 null ⇒ 上层把全部条目记 `unjudged`（不猜、不默认维持）。
Map<String, Object?>? _extractJsonObject(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final decoded = _tryDecode(text.substring(start, end + 1));
  return decoded is Map<String, Object?> ? decoded : null;
}

Object? _tryDecode(String text) {
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}
