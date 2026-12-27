// ─────────────────────────────────────────────────────────────
// diagnosis_scope — 范围诊断的「范围」：解析 / 阈值 / 预估（纯函数，无 IO）
//
// 舰长口径（2026-12-27）：闸门卡「正文字数 + 章数」，**不卡文件字节** ——
// 同一本书 txt 240KB / epub 300KB 差 25%，正文都是 12 万字；而诊断成本只跟
// 正文字数（单次 prompt 大小）与章数（调用次数）有关。文件大小只在导入解析
// 那一层有意义。
//
// 预估系数取自本机账本 `outputs/llm_usage.jsonl` 实测（2026-12-27 读数：
// 497 行，其中 491 条带正数字符数与提示 token）：
//   · prompt tokens ≈ 0.58 × 输入字符数（中位 0.581；p25 0.563 / p75 0.589）
//   · 单次输出 tokens 中位 1744
//   · 单次耗时 中位 9.1s / p75 18.6s / p90 42.4s
// **只报 token 与耗时，不报金额**：`llm_cost.dart` 的裁定是「花多少记多少」，
// 单价是厂商私有且会变、本机无从核实的事实，折算金额等于向用户断言无据数字。
// ─────────────────────────────────────────────────────────────

/// 范围里的一章（只带诊断需要的三样：身份、标题、字数）。
class ScopeChapter {
  final String id;
  final String title;
  final int words;

  const ScopeChapter({required this.id, this.title = '', this.words = 0});
}

/// 一次范围诊断的目标区间（[fromNo]..[toNo] 为 1 基展示序，含两端）。
class DiagnosisScope {
  final String manuscriptId;
  final List<ScopeChapter> chapters;
  final int fromNo;
  final int toNo;

  const DiagnosisScope({
    required this.manuscriptId,
    required this.chapters,
    required this.fromNo,
    required this.toNo,
  });

  int get chapterCount => chapters.length;

  int get wordCount => chapters.fold<int>(0, (sum, ch) => sum + ch.words);

  List<String> get chapterIds => [for (final ch in chapters) ch.id];

  bool get isEmpty => chapters.isEmpty;

  /// 正文过短（总字数 < [kScopeMinWords]）：仍真跑，但判词只能作参考，
  /// 卡面必须明示「正文偏短」，不许据此说「没检出问题」。
  bool get isShort => wordCount < kScopeMinWords;

  /// 「第 3–14 章（共 12 章 · 9.8 万字）」——范围声明，卡面与早评共用同一句。
  String get label {
    final words = wordCount >= 10000
        ? '${(wordCount / 10000).toStringAsFixed(1)} 万字'
        : '$wordCount 字';
    return '第 $fromNo–$toNo 章（共 $chapterCount 章 · $words）';
  }
}

/// 免打扰线：不超过「3 章 且 1.2 万字」直接全量跑，不弹确认。
/// 两个数都是**可调的产品口径**，不是物理上限；改这里即可整体收紧/放宽。
const int kScopeAutoMaxChapters = 3;
const int kScopeAutoMaxWords = 12000;

/// 正文过短阈值：总字数低于此值仍真跑，但判词只作参考（口径见 [DiagnosisScope.isShort]）。
const int kScopeMinWords = 300;

/// 该范围是否要先出「范围与开销确认」。
bool needsScopeConfirm(DiagnosisScope scope) =>
    scope.chapterCount > kScopeAutoMaxChapters ||
    scope.wordCount > kScopeAutoMaxWords;

/// 按 1 基展示序切片；越界/倒置/空列表都返回 null（由调用方决定怎么提示，
/// 不在这里编造一个「默认范围」——静默兜底正是「前 2 章冒充全书」的病根）。
DiagnosisScope? resolveScope({
  required String manuscriptId,
  required List<ScopeChapter> ordered,
  required int fromNo,
  required int toNo,
}) {
  if (ordered.isEmpty || fromNo < 1 || toNo > ordered.length || fromNo > toNo) {
    return null;
  }
  return DiagnosisScope(
    manuscriptId: manuscriptId,
    chapters: ordered.sublist(fromNo - 1, toNo),
    fromNo: fromNo,
    toNo: toNo,
  );
}

/// 一次范围诊断的开销预估（区间，不给点值）。
class ScopeEstimate {
  final int calls;
  final int inputTokens;
  final int outputTokens;
  final Duration p50;
  final Duration p90;

  const ScopeEstimate({
    required this.calls,
    required this.inputTokens,
    required this.outputTokens,
    required this.p50,
    required this.p90,
  });

  int get totalTokens => inputTokens + outputTokens;

  /// 「12 次调用 · 约 15.9 万 tokens · 2–8 分钟」
  String get label {
    final tok = totalTokens >= 10000
        ? '${(totalTokens / 10000).toStringAsFixed(1)} 万 tokens'
        : '$totalTokens tokens';
    return '$calls 次调用 · 约 $tok · ${_minutes(p50)}–${_minutes(p90)} 分钟';
  }

  static String _minutes(Duration d) =>
      d.inSeconds < 60 ? '${d.inSeconds} 秒' : '${(d.inSeconds / 60).ceil()}';
}

/// 诊断 prompt 的脚手架字符数（指令 + 判据 + 协议说明），与章节正文分开计。
/// 取 3500：账本里 chars_in 与章节字数的差值中位落在这个量级。
const int kPromptScaffoldChars = 3500;

const double kPromptTokensPerChar = 0.58; // 账本实测中位
const int kOutputTokensPerCall = 1744; // 账本实测中位
const double kCallSecondsP50 = 9.1;
const double kCallSecondsP90 = 42.4;

/// 按章节字数逐次累加，不取平均值 —— 一本书里 3000 字的短章和 1.2 万字的长章，
/// 调用次数相同、token 差 4 倍，平均会把预估拉偏。
ScopeEstimate estimateScope(DiagnosisScope scope) {
  var inputTokens = 0.0;
  for (final ch in scope.chapters) {
    inputTokens += (ch.words + kPromptScaffoldChars) * kPromptTokensPerChar;
  }
  final calls = scope.chapterCount;
  return ScopeEstimate(
    calls: calls,
    inputTokens: inputTokens.round(),
    outputTokens: calls * kOutputTokensPerCall,
    p50: Duration(seconds: (calls * kCallSecondsP50).round()),
    p90: Duration(seconds: (calls * kCallSecondsP90).round()),
  );
}
