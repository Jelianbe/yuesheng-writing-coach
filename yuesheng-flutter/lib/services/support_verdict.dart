// ─────────────────────────────────────────────────────────────
// support_verdict — 结论↔证据**支撑判定**（`T-20261211 队列5`）
//
// 与队列2「引文在不在正文」**严格分离、互不代偿**：
//   · 队列2（`evidence_in_chapter` / `quote_verifier`）判「这句引文是不是原文」；
//   · 本文件判「这句引文够不够撑这句结论」——引文逐字存在 **不等于** 结论成立
//     （外部读数：逐字 98.0% 命中 vs 完全支持 37.1%；ALCE 50%）。
//
// 判据（确定性、零模型调用、零新文案）：
//   结论（现象句）里的**可数事实词**（次数 / 位置分布 / 跨章呼应，真源与
//   `editor_countable_fact.countableFactTokens` 同一组正则）必须**在引文里也出现**。
//   全部出现 ⇒ `supported`；缺任意一条 ⇒ `weak`（并回报缺哪几条）。
//
// 为什么不判「语义蕴含」：Flutter 侧没有判官模型，用相似度猜支持率是伪造读数
// （纪律债 4 的同类）。本层只给**可复核的下界**：承诺的可数事实对不上，就是撑不住。
// 反过来说，`supported` 也不代表结论对——它只代表「这句话没在事实数上撒谎」，
// 真正的 entailment 判官另立卡（回执 §六 已写明）。
// ─────────────────────────────────────────────────────────────

import '../utils/editor_countable_fact.dart';
import 'evidence_in_chapter.dart';

/// 三态。`notMeasured` 是「本层不判」，**不是**「撑住了」。
enum SupportVerdict {
  /// 无引文 / 现象句无可数事实 ⇒ 本层不判（不拿「没测」当「撑住」或「撑不住」）。
  notMeasured,

  /// 现象句的可数事实词在引文里全部能找到。
  supported,

  /// 有一条以上事实词在引文里找不到 ⇒ 引文撑不住这句结论。
  weak,
}

/// 单条结论的支撑判定结果。
class SupportJudgement {
  const SupportJudgement({
    required this.verdict,
    this.unsupportedFacts = const [],
  });

  final SupportVerdict verdict;

  /// `weak` 时缺哪几条事实词（原词，供回执与审计面逐条复核）。
  final List<String> unsupportedFacts;

  @override
  String toString() =>
      'SupportJudgement($verdict, missing=${unsupportedFacts.join('|')})';
}

/// 判一条结论（现象句 / 症候描述）能不能被它的引文撑住。
///
/// [claim] 结论本体；[evidence] 引文列表（同一结论的全部引文**合起来**算）。
/// [chapterText] 给了正文时，先把不落在本章正文里的引文剔出支撑判定的
/// haystack；过滤后为空 ⇒ [SupportVerdict.notMeasured]（不拿「没正文 / 编串」
/// 撑住结论）。未传正文时行为与现状一致。
SupportJudgement judgeSupport({
  required String claim,
  required List<String> evidence,
  String? chapterText,
}) {
  final rawQuotes = evidence.where((e) => e.trim().isNotEmpty).toList();
  final hasSource = chapterText?.trim().isNotEmpty ?? false;
  final quotes = hasSource
      ? rawQuotes.where((e) => evidenceInChapter(e, chapterText)).toList()
      : rawQuotes;
  if (quotes.isEmpty) {
    return const SupportJudgement(verdict: SupportVerdict.notMeasured);
  }
  final facts = countableFactTokens(claim);
  // 无可数事实：本层判不了（不越界替可数闸判，也不替语义蕴含判）。
  if (facts.isEmpty) {
    return const SupportJudgement(verdict: SupportVerdict.notMeasured);
  }
  final haystack = _collapse(foldNumeralsToDigits(quotes.join('｜')));
  final missing = <String>[
    for (final fact in facts)
      if (!_factFound(fact, haystack)) fact,
  ];
  return SupportJudgement(
    verdict: missing.isEmpty ? SupportVerdict.supported : SupportVerdict.weak,
    unsupportedFacts: missing,
  );
}

/// 一条事实词在引文里算不算「出现」。
///
/// 两种形态都认：原词（`第三次`），以及去掉序数前缀后的词（`三次`）—— 现象句常写
/// 「第 3 次推进变慢」，引文只写「试了三次」；这是同一条事实，只认原词会判假弱。
bool _factFound(String fact, String haystack) {
  final forms = <String>{_collapse(foldNumeralsToDigits(fact))};
  if (fact.startsWith('第') && fact.length > 1) {
    forms.add(_collapse(foldNumeralsToDigits(fact.substring(1))));
  }
  return forms.any(haystack.contains);
}

/// 去掉全部空白：`3 次` 与 `3次`、`第 5 章` 与 `第5章` 是同一条事实。
/// 中文文本里空白不承载语义，只承载排版（模型输出常在数字与量词间加空格）。
String _collapse(String text) => text.replaceAll(RegExp(r'\s+'), '');

/// 一组结论的支撑率（只统计 `measured` 的那部分：`supported / measured`）。
///
/// 「未测」不进分母 —— 否则把「没给正文」的轮次算成 0% 支持率，是最常见的伪读数。
class SupportRate {
  const SupportRate({
    required this.measured,
    required this.supported,
    required this.weak,
  });

  final int measured;
  final int supported;
  final int weak;

  /// 没有 measured 样本 ⇒ null（未测 ≠ 0 命中）。
  double? get rate => measured == 0 ? null : supported / measured;

  /// 一行日志口径（`support 3/4=75.0% weak=1 not_measured=2`）。
  String get summary {
    final pct = rate == null ? 'n/a' : '${(rate! * 100).toStringAsFixed(1)}%';
    return 'support $supported/$measured=$pct weak=$weak';
  }

  static SupportRate of(Iterable<SupportJudgement> judgements) {
    var measured = 0;
    var supported = 0;
    var weak = 0;
    for (final j in judgements) {
      switch (j.verdict) {
        case SupportVerdict.notMeasured:
          break;
        case SupportVerdict.supported:
          measured++;
          supported++;
        case SupportVerdict.weak:
          measured++;
          weak++;
      }
    }
    return SupportRate(measured: measured, supported: supported, weak: weak);
  }
}

// ─────────────────────────────────────────────────────────────
// 数字口径：中文数字与阿拉伯数字互认
//
// 为什么必须认两边：现象句写「三次」、引文写「3 次」是同一条事实；只做字面比较
// 会把真撑住的判成撑不住（假弱）。反向也一样。
// 只折叠**可解析**的连写中文数字（≤4 字、值 < 10000），解析不出来的原样保留——
// 不猜（「七八次」这种约数一旦折算就是在编数字）。
// ─────────────────────────────────────────────────────────────

const Map<String, int> _kCnDigits = {
  '零': 0,
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
};

const Map<String, int> _kCnUnits = {'十': 10, '百': 100, '千': 1000};

bool _isCnNumeralChar(String ch) =>
    _kCnDigits.containsKey(ch) || _kCnUnits.containsKey(ch);

/// 「二十三」→ 23、「十」→ 10、「一百二十三」→ 123；解析不出来 ⇒ null。
///
/// 被判为不可解析的三类一律原样保留（不猜）：
///   · 连写两个数字字符（`七八` 这种约数，折算任何一侧都是编数字）；
///   · 超过 5 字的长串（没有对应的确定读法）；
///   · 含非数字非单位字符。
int? parseChineseNumeral(String run) {
  if (run.isEmpty || run.length > 5) return null;
  var section = 0;
  var digit = 0;
  var seen = false;
  var lastWasDigit = false;
  for (final ch in run.split('')) {
    if (ch == '零') {
      // 占位零（`一百零三`）：不改值，只为让后续数字能接上。
      seen = true;
      lastWasDigit = false;
      continue;
    }
    final d = _kCnDigits[ch];
    if (d != null) {
      if (lastWasDigit) return null;
      digit = d;
      seen = true;
      lastWasDigit = true;
      continue;
    }
    final unit = _kCnUnits[ch];
    if (unit == null) return null;
    section += (digit == 0 ? 1 : digit) * unit;
    digit = 0;
    seen = true;
    lastWasDigit = false;
  }
  return seen ? section + digit : null;
}

/// 把串里可解析的连写中文数字换成阿拉伯数字（其余字符原样保留）。
String foldNumeralsToDigits(String text) {
  if (text.isEmpty) return text;
  final buffer = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (!_isCnNumeralChar(ch)) {
      buffer.write(ch);
      i++;
      continue;
    }
    var end = i;
    while (end < text.length && _isCnNumeralChar(text[end])) {
      end++;
    }
    final run = text.substring(i, end);
    final value = parseChineseNumeral(run);
    if (value == null) {
      buffer.write(run);
    } else {
      buffer.write(value);
    }
    i = end;
  }
  return buffer.toString();
}
