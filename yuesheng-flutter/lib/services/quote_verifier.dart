// ─────────────────────────────────────────────────────────────
// quote_verifier — 引文校验器（归一化 + 边界 + 省略号分段 + 四态 + misquoteRate）
//
// 借的规格（github 调研，见 `.ai/reports/2026-12-11-扫描记录机制-层图与排坑.md`）：
//   · lodge-verbatim（Apache-2.0，纯 Python 零依赖）：
//       NFKC 逐字母折叠、引号/破折号族归一、软连字符删除、**行末连字符两读**、
//       空白串折叠为单空格、其余一律不变（大小写/数字/词序/标点必须一致）、
//       词边界（`$4.2` 不命中 `$4.25`、`cat` 不命中 `concatenate`）、
//       每个规范化字符记住来源 ⇒ 命中可反查原文。
//   · misquote（MIT，零依赖）：四态 exact / same words / altered（列改增删）/
//       NOT FOUND、省略号分段各自按原序出现、**短于 4 词跳过**、
//       门禁读数 `misquoteRate = (altered + notFound) / quotes`。
//   · 两家共同的限制：只验措辞，不验归属（"A correct quote credited to the
//     wrong person passes"）⇒ 归属是另一层的事，本文件不声称解决。
//
// ★ 本文件是**中文场景的自写归一化**，不是完整 NFKC（零依赖优先，理由：一个
//   依赖换一张规则表不划算）。覆盖范围写死在 [_foldChar]：全半角 ASCII、
//   全角空格、引号族、破折号/连字符族、软连字符、空白折叠。
//   **故意不折**：上标/下标（`5²` ≠ `52`）、带圈数字（`①` ≠ `1`）、分数、
//   大小写、繁简 —— 与 lodge-verbatim 同口径（宁可判不合规，不可判「差不多对」）。
//
// 纪律（舰长 2026-12-11 裁断）：
//   · 不许做成「读取面全挡」：失败一律**带条数**返回，调用方据此出文案；
//   · 省略号判定用**整段原文**：片段必须按原序出现且相邻间隔 ≤ 300 字
//     （省略号能藏「不」字，不比间隔就会把「片段都对、意思相反」判通过）；
//   · 短引文跳过（< [kQuoteMinChars] 字）——防单字假阳性；跳过的也算一条
//     （进 [QuoteVerification.skippedShort]，**不进分母**，与锚定探针同纪律）。
// ─────────────────────────────────────────────────────────────

/// 短引文跳过的字数下限（「短于 4 词」在中文里退化为 4 字）。
const int kQuoteMinChars = 4;

/// 省略号引文相邻片段之间的最大原文间隔（字）。
const int kQuoteEllipsisMaxGap = 300;

/// 四态（`misquote` 口径，中文按「字」计）。
enum QuoteVerdict {
  /// 原文逐字出现（未做任何归一化就能找到）。
  exact,

  /// 归一化后命中（差异只在空白/引号/破折号/全半角）。
  sameWords,

  /// 近似命中（措辞有改增删）——读数计量用，**不用于门禁**。
  altered,

  /// 原文里找不到。
  notFound,

  /// 短引文跳过（不参与判定，不进分母）。
  skipped,
}

extension QuoteVerdictX on QuoteVerdict {
  /// 是否「在正文里」（门禁口径：exact + sameWords）。
  bool get inSource =>
      this == QuoteVerdict.exact || this == QuoteVerdict.sameWords;

  String get code => switch (this) {
    QuoteVerdict.exact => 'exact',
    QuoteVerdict.sameWords => 'same_words',
    QuoteVerdict.altered => 'altered',
    QuoteVerdict.notFound => 'not_found',
    QuoteVerdict.skipped => 'skipped',
  };
}

/// 单条引文的校验结果。
class QuoteCheck {
  const QuoteCheck({
    required this.quote,
    required this.verdict,
    this.span,
    this.addedChars = const [],
    this.removedChars = const [],
    this.segments = 0,
  });

  final String quote;
  final QuoteVerdict verdict;

  /// 命中区间（原文坐标 `[start, end)`）；未命中 / 跳过为 null。
  final List<int>? span;

  /// `altered` 时多出的字（近似分级，供读数）。
  final List<String> addedChars;

  /// `altered` 时缺的字。
  final List<String> removedChars;

  /// 省略号引文的片段条数（不含省略号本身；无省略号为 1）。
  final int segments;

  bool get inSource => verdict.inSource;

  String get summary => '${verdict.code}${span == null ? '' : ' $span'}';
}

/// 批量读数（`misquoteRate` 的分母口径写死在这里，调用方不得自算）。
class QuoteVerification {
  const QuoteVerification({
    required this.total,
    required this.exact,
    required this.sameWords,
    required this.altered,
    required this.notFound,
    required this.skippedShort,
    required this.measured,
  });

  final int total;
  final int exact;
  final int sameWords;
  final int altered;
  final int notFound;
  final int skippedShort;

  /// 是否测过（有正文）。
  final bool measured;

  /// 分母：参与判定的引文条数（不含短引文跳过）。
  int get denominator => exact + sameWords + altered + notFound;

  /// `(altered + notFound) / quotes`；**null = 未测 / 无引文**，不是 0。
  double? get misquoteRate =>
      measured && denominator > 0 ? (altered + notFound) / denominator : null;

  /// 在正文里的条数。
  int get inSourceCount => exact + sameWords;

  String get summary => measured
      ? 'quotes=$denominator in=$inSourceCount altered=$altered '
            'nf=$notFound short=$skippedShort misquote=${_fmt(misquoteRate)}'
      : 'quotes skipped(no_source_text) short=$skippedShort';

  static String _fmt(double? v) => v == null ? 'n/a' : v.toStringAsFixed(3);
}

// ─────────────────────────────────────────────────────────────
// 归一化（中文场景的自写版，覆盖范围见文件头）
// ─────────────────────────────────────────────────────────────

/// 折叠单字符（一对一，长度不变）。
String _foldChar(String c) {
  final code = c.codeUnitAt(0);
  if (code == 0x3000) return ' '; // 全角空格
  if (code == 0x00AD) return ''; // 软连字符：删除（返回空串 ⇒ 长度变，调用方拼）
  if (code >= 0xFF01 && code <= 0xFF5E) {
    return String.fromCharCode(code - 0xFEE0); // 全角 ASCII
  }
  const map = <String, String>{
    // 引号族 → ' / "
    '\u201C': '"', '\u201D': '"', '\u201E': '"', '\u201F': '"',
    '\u00AB': '"', '\u00BB': '"',
    '\u300C': '"', '\u300D': '"', '\u300E': '"', '\u300F': '"',
    '\u2018': "'", '\u2019': "'", '\u201A': "'", '\u201B': "'",
    '\u2032': "'", '\u2033': '"',
    // 破折号 / 连字符 / 减号族 → '-'
    '\u2014': '-', '\u2013': '-', '\u2010': '-', '\u2011': '-',
    '\u2012': '-', '\u2015': '-', '\u2212': '-',
    // 中文标点（仅统一到 ASCII，不改语义）
    '。': '.', '、': ',',
  };
  return map[c] ?? c;
}

bool _isSpace(String c) =>
    c == ' ' ||
    c == '\n' ||
    c == '\r' ||
    c == '\t' ||
    c == '\u3000' ||
    c == '\u00A0' ||
    c == '\u2007' ||
    c == '\u202F';

/// 折叠后的文本 + **逐字原文坐标**（`text[i]` 对应原文 `[starts[i], ends[i])`）。
///
/// 2026-12-11 增（第 4 项 `evidence{source,span}`）：`span` 必须由**本地归一化
/// 匹配算出**，不信模型自报区间 —— Varity 的结论是「LLM 自报 span 不可作
/// ground truth」（`.ai/reports/2026-12-11-技术调研-引文校验与错位.md` §五.8）。
/// 坐标口径与 [normalizeForMatch] **同一张折叠表**（一致性由
/// `quote_verifier_test` 的「两实现同折」用例钉住）。
class FoldedMatchText {
  const FoldedMatchText({
    required this.text,
    required this.starts,
    required this.ends,
  });

  final String text;

  /// 每个折叠字符在原文的起始下标。
  final List<int> starts;

  /// 每个折叠字符在原文的结束下标（不含）。空白串 / 连字符串折叠时覆盖整段。
  final List<int> ends;

  /// 折叠串里 `[at, at + len)` 命中的原文区间 `[start, end)`。
  List<int> spanOf(int at, int len) {
    final last = at + len - 1;
    return [starts[at], ends[last]];
  }
}

/// 与 [normalizeForMatch] 等价的折叠，但保留逐字原文坐标。
FoldedMatchText foldWithOffsets(String s) {
  final buf = StringBuffer();
  final starts = <int>[];
  final ends = <int>[];
  var pendingSpace = false;
  var pendingSpaceAt = -1;
  var started = false;
  var lastWasDash = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (_isSpace(c)) {
      if (started) {
        if (!pendingSpace) pendingSpaceAt = i;
        pendingSpace = true;
      }
      continue;
    }
    final folded = _foldChar(c);
    if (folded.isEmpty) continue; // 软连字符
    if (pendingSpace) {
      // 破折号/连字符后紧跟空白时不补空格：`甲- 乙` 与 `甲-乙` 同读
      if (!lastWasDash) {
        buf.write(' ');
        starts.add(pendingSpaceAt);
        ends.add(i);
      }
      pendingSpace = false;
      pendingSpaceAt = -1;
    }
    // 连字符族连续出现折叠为一个（中文破折号 `——` = 两个 em dash）：
    // 前一个 '-' 的结束坐标向后吃掉这一个，保证 span 覆盖整段折号。
    if (folded == '-' && lastWasDash) {
      ends[ends.length - 1] = i + 1;
      continue;
    }
    buf.write(folded);
    starts.add(i);
    ends.add(i + 1);
    lastWasDash = folded == '-';
    started = true;
  }
  return FoldedMatchText(text: buf.toString(), starts: starts, ends: ends);
}

/// 归一化：逐字符折叠 → 空白串折叠为单空格 → 两端 trim。
///
/// 返回的串用于匹配；需要**原文坐标**时用 [foldWithOffsets]（同一张折叠表），
/// 或走 `p0_verify/anchor.dart`（报批稿引文锚点，口径不同）。
String normalizeForMatch(String s) {
  final buf = StringBuffer();
  var pendingSpace = false;
  var started = false;
  var lastWasDash = false;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (_isSpace(c)) {
      if (started) pendingSpace = true;
      continue;
    }
    final folded = _foldChar(c);
    if (folded.isEmpty) continue; // 软连字符
    if (pendingSpace) {
      // 破折号/连字符后紧跟空白时不补空格：`甲- 乙` 与 `甲-乙` 同读
      if (!lastWasDash) buf.write(' ');
      pendingSpace = false;
    }
    // 连字符族连续出现折叠为一个（中文破折号 `——` = 两个 em dash）
    if (folded == '-' && lastWasDash) continue;
    buf.write(folded);
    lastWasDash = folded == '-';
    started = true;
  }
  return buf.toString();
}

/// 「行末连字符两读」的第二种读法：**保留**连字符、去掉其后的换行空白。
///
/// 第一种读法见 [_joinedReading]（连写）。
String _hyphenKeptReading(String normalized) =>
    normalized.replaceAll(RegExp(r'-\s+(?=\w)'), '-');

/// 「行末连字符两读」的连写读法：去掉全部连字符再比。
///
/// 与 [_hyphenKeptReading] 成对：`recog-\nnised` 在归一化后残留 `recog-nised`
/// （归一化把换行后的空白丢在连字符后不补空格），两种读法各试一次。
String _joinedReading(String normalized) => normalized.replaceAll('-', '');

bool _isAsciiAlnum(String c) {
  final code = c.codeUnitAt(0);
  return (code >= 0x30 && code <= 0x39) || // 0-9
      (code >= 0x41 && code <= 0x5A) || // A-Z
      (code >= 0x61 && code <= 0x7A); // a-z
}

/// 数字/词内部不断字的字符（数字里 `. , / : -` 不断词，见 lodge-verbatim）。
bool _isTokenGlue(String c) =>
    const {'.', ',', '/', ':', '-', '_', '%'}.contains(c);

/// 中文数字/单位（`4.2万` 不命中 `4.25万`：`万` 算数字尾巴）。
bool _isCjkNumberUnit(String c) =>
    const {'万', '亿', '千', '百', '个', '元', '岁', '年', '月', '日', '次'}.contains(c);

/// 边界检查：命中不得从词/数字中间起止。
bool _boundaryOk(String hay, int start, int end, String needle) {
  final first = needle[0];
  final last = needle[needle.length - 1];
  if (start > 0) {
    final prev = hay[start - 1];
    if ((_isAsciiAlnum(first) || _isTokenGlue(first)) &&
        (_isAsciiAlnum(prev) || _isTokenGlue(prev))) {
      return false;
    }
    if (first == '.' || first == ',') return false;
  }
  if (end < hay.length) {
    final next = hay[end];
    if ((_isAsciiAlnum(last) || _isCjkNumberUnit(last) || last == '.') &&
        (_isAsciiAlnum(next) || _isTokenGlue(next))) {
      return false;
    }
  }
  return true;
}

/// 在 [hay] 里找 [needle]，位置满足词边界。返回首个合法位置（-1 = 未命中）。
int _indexOfBounded(String hay, String needle, [int from = 0]) {
  if (needle.isEmpty) return -1;
  var i = hay.indexOf(needle, from);
  while (i >= 0) {
    if (_boundaryOk(hay, i, i + needle.length, needle)) return i;
    i = hay.indexOf(needle, i + 1);
  }
  return -1;
}

final RegExp _kEllipsis = RegExp(r'……|…|\.\.\.');

/// 校验**一条**引文（含省略号分段）。
QuoteCheck checkQuote(String quote, String? source) {
  final raw = quote.trim();
  if (raw.isEmpty || source == null || source.trim().isEmpty) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.notFound);
  }
  if (raw.replaceAll(RegExp(r'\s'), '').length < kQuoteMinChars) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.skipped, segments: 1);
  }

  // ① 原文逐字（快路，不做任何归一化；**同样要过词边界**——
  //     `$4.2` 是 `$4.25` 的前缀，只比 indexOf 会把它判成 exact)
  var exactAt = source.indexOf(raw);
  while (exactAt >= 0) {
    if (_boundaryOk(source, exactAt, exactAt + raw.length, raw)) break;
    exactAt = source.indexOf(raw, exactAt + 1);
  }
  if (exactAt >= 0) {
    return QuoteCheck(
      quote: raw,
      verdict: QuoteVerdict.exact,
      span: [exactAt, exactAt + raw.length],
      segments: 1,
    );
  }

  final src = normalizeForMatch(source);
  final quoteN = normalizeForMatch(raw);

  // ② 省略号：分段按原序 + 间隔有界（判定用整段原文）
  if (_kEllipsis.hasMatch(raw)) {
    return _checkSegmented(raw, quoteN, src);
  }
  // ③ 归一化后命中（含行末连字符两读）
  return _checkNormalized(raw, quoteN, src);
}

/// ② 之后的无省略号分支：归一化 / 两读 / 近似 / 未命中（拆出以守 R-019）。
QuoteCheck _checkNormalized(String raw, String quoteN, String src) {
  final at = _indexOfBounded(src, quoteN);
  if (at >= 0) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.sameWords, segments: 1);
  }
  final joinedSrc = _joinedReading(src);
  if (_indexOfBounded(joinedSrc, _joinedReading(quoteN)) >= 0) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.sameWords, segments: 1);
  }
  final keptSrc = _hyphenKeptReading(src);
  if (_indexOfBounded(keptSrc, _hyphenKeptReading(quoteN)) >= 0) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.sameWords, segments: 1);
  }
  final near = _alteredAgainst(src, quoteN);
  if (near != null) return near;
  return QuoteCheck(quote: raw, verdict: QuoteVerdict.notFound, segments: 1);
}

/// 省略号引文：**全部片段**命中、按原序、相邻间隔 ≤ [kQuoteEllipsisMaxGap]。
QuoteCheck _checkSegmented(String raw, String quoteN, String src) {
  final parts = quoteN
      .split(_kEllipsis)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.length <= 1) {
    return QuoteCheck(quote: raw, verdict: QuoteVerdict.sameWords, segments: 1);
  }
  var prevEnd = -1;
  for (final part in parts) {
    final at = _indexOfBounded(src, part, prevEnd >= 0 ? prevEnd : 0);
    if (at < 0) {
      return QuoteCheck(
        quote: raw,
        verdict: QuoteVerdict.notFound,
        segments: parts.length,
      );
    }
    if (prevEnd >= 0 && at - prevEnd > kQuoteEllipsisMaxGap) {
      return QuoteCheck(
        quote: raw,
        verdict: QuoteVerdict.altered,
        segments: parts.length,
        removedChars: const ['<间隔超限>'],
      );
    }
    prevEnd = at + part.length;
  }
  return QuoteCheck(
    quote: raw,
    verdict: QuoteVerdict.sameWords,
    span: [0, 0],
    segments: parts.length,
  );
}

/// 近似命中：用引文的前 10 字在源里定位，取等长窗口比字符重合率（≥0.85 判 altered）。
///
/// 只用于 `misquoteRate` 的分级读数，**不用于门禁** —— 门禁只认 exact/sameWords。
QuoteCheck? _alteredAgainst(String src, String quoteN) {
  if (quoteN.length < 10) return null;
  final anchorText = quoteN.substring(0, 10);
  final at = _indexOfBounded(src, anchorText);
  if (at < 0) return null;
  final end = at + quoteN.length;
  if (end > src.length) return null;
  final window = src.substring(at, end);
  var same = 0;
  for (var i = 0; i < quoteN.length; i++) {
    if (window[i] == quoteN[i]) same++;
  }
  final ratio = same / quoteN.length;
  if (ratio < 0.85) return null;
  final added = <String>[];
  final removed = <String>[];
  for (var i = 0; i < quoteN.length; i++) {
    if (window[i] != quoteN[i]) added.add(quoteN[i]);
  }
  return QuoteCheck(
    quote: quoteN,
    verdict: QuoteVerdict.altered,
    span: [at, end],
    addedChars: added,
    removedChars: removed,
    segments: 1,
  );
}

/// 批量校验 + `misquoteRate` 读数。
QuoteVerification verifyQuotes(List<String> quotes, String? source) {
  final measured = source != null && source.trim().isNotEmpty;
  var exact = 0, same = 0, altered = 0, notFound = 0, skipped = 0;
  for (final q in quotes) {
    final check = checkQuote(q, source);
    switch (check.verdict) {
      case QuoteVerdict.exact:
        exact++;
      case QuoteVerdict.sameWords:
        same++;
      case QuoteVerdict.altered:
        altered++;
      case QuoteVerdict.notFound:
        notFound++;
      case QuoteVerdict.skipped:
        skipped++;
    }
  }
  return QuoteVerification(
    total: quotes.length,
    exact: exact,
    sameWords: same,
    altered: altered,
    notFound: notFound,
    skippedShort: skipped,
    measured: measured,
  );
}
