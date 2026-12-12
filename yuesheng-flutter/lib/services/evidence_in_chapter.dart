// ─────────────────────────────────────────────────────────────
// evidence_in_chapter — 「引文是否逐字落在本章正文里」的门禁外壳 + 入参双指纹
//
// 归一化与四态判定**只有一份实现**：`quote_verifier.dart`。本文件只做两件事：
//   1. 把四态收成门禁口径的布尔（`exact` / `same_words` ⇒ 在正文里）；
//   2. 整章入参的双指纹（首段 20 字 + 末段 20 字），供 ④ 入参层判「全文进没进 prompt」。
//
// 为什么门禁只认 exact / same_words：`altered`（措辞有改增删）是「像但不对」，
// 近似分级的用途是 misquoteRate 读数，拿它放行就会把「编得像证据」做精致。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/quote_verifier.dart';

/// 读不到本章正文时的原因标记（具名常量，不许空串 —— 空串无法被日志检索）。
const String kEvidenceGateNoSource = 'no_source_text';

/// 引文命中率读数（**未测 ≠ 0**）。
class EvidenceHitRate {
  const EvidenceHitRate({
    required this.total,
    required this.hit,
    required this.empty,
    required this.short,
    required this.measured,
  });

  /// 参与判定的引文条数（不含空白 / 短引文跳过）。
  final int total;

  /// 在正文里的条数（exact + same_words）。
  final int hit;

  /// 空白引文条数（缺字段，不是「无据」）。
  final int empty;

  /// 短引文跳过条数（不进分母）。
  final int short;

  /// 是否真的测过（有正文）。
  final bool measured;

  int get unbacked => total - hit;

  /// `null` = 未测 / 无引文；不是 0 命中。
  double? get rate => measured ? (total == 0 ? null : hit / total) : null;

  String get summary => measured
      ? 'evidence hit $hit/$total empty=$empty short=$short'
      : 'evidence hit skipped($kEvidenceGateNoSource) empty=$empty short=$short';
}

/// **门禁判据**：这条 evidence 是否逐字落在本章正文里。
///
/// [evidence] 空白 ⇒ 不通过；[chapterText] 为 `null` / 空白 ⇒ 不通过
/// （读不到原文无从证伪，放行等于把「没测」读成「有据」）。
bool evidenceInChapter(String? evidence, String? chapterText) {
  final e = evidence?.trim() ?? '';
  if (e.isEmpty) return false;
  if ((chapterText?.trim().isEmpty ?? true)) return false;
  return checkQuote(e, chapterText).inSource;
}

/// 切片比对结论（A 版本地回比）。
///
/// 边界口径：`untested` = 无正文（未测，不下「编造」结论）；`skipped` = 引文空白
/// 或短引文（< 4 字）跳过；其余四态复用 [checkQuote] 的归一化与判定。
///
/// 本层只判「字符串在不在正文」：不比对、不采信任何模型自报区间，
/// 也不推断模型是否知道位置 / 定位是否准确。
enum SliceVerdict { exact, sameWords, altered, notFound, skipped, untested }

/// 单条切片比对结果。
class SliceCompareResult {
  const SliceCompareResult({required this.verdict});

  final SliceVerdict verdict;

  /// 引文是否落在本章正文里（门禁口径：exact + sameWords）。
  bool get inSource =>
      verdict == SliceVerdict.exact || verdict == SliceVerdict.sameWords;
}

/// 切片回比：把引文 [citedText] 与章正文 [chapterText] 逐字比对（归一化与四态
/// 只复用 [checkQuote] 一份实现，不另造措辞态）。
///
/// 顺序：无正文 ⇒ [SliceVerdict.untested]（未测，不下编造结论）；引文空白 ⇒
/// [SliceVerdict.skipped]；否则按 [checkQuote] 映射四态。
SliceCompareResult sliceCompare(String? citedText, String? chapterText) {
  final cited = citedText?.trim() ?? '';
  final hasSource = chapterText?.trim().isNotEmpty ?? false;
  if (!hasSource) {
    return const SliceCompareResult(verdict: SliceVerdict.untested);
  }
  if (cited.isEmpty) {
    return const SliceCompareResult(verdict: SliceVerdict.skipped);
  }
  final check = checkQuote(cited, chapterText);
  return SliceCompareResult(
    verdict: switch (check.verdict) {
      QuoteVerdict.exact => SliceVerdict.exact,
      QuoteVerdict.sameWords => SliceVerdict.sameWords,
      QuoteVerdict.altered => SliceVerdict.altered,
      QuoteVerdict.notFound => SliceVerdict.notFound,
      QuoteVerdict.skipped => SliceVerdict.skipped,
    },
  );
}

/// 批量判定并给读数（分母口径写死在这里，调用方不得自算）。
EvidenceHitRate measureEvidenceHitRate(
  List<String> evidence,
  String? chapterText,
) {
  final measured = chapterText?.trim().isNotEmpty ?? false;
  var hit = 0;
  var empty = 0;
  var short = 0;
  var total = 0;
  for (final e in evidence) {
    if (e.trim().isEmpty) {
      empty++;
      continue;
    }
    final check = checkQuote(e, chapterText);
    if (check.verdict == QuoteVerdict.skipped) {
      short++;
      continue;
    }
    total++;
    if (measured && check.inSource) hit++;
  }
  return EvidenceHitRate(
    total: total,
    hit: hit,
    empty: empty,
    short: short,
    measured: measured,
  );
}

// ─────────────────────────────────────────────────────────────
// ④ 入参层 · 整章双指纹契约（离线可验、不花钱、能变红）
//
// 为什么用「首段 20 字 + 末段 20 字」而不是抽样中段：位置效应实测
// `chars_in 3378 < 章正文 3583` ⇒ 一旦裁在中段，正是模型最不看的位置（双杀）。
// 首尾两处同时缺/在，是「整章进没进 prompt」最省事也最难伪造的证据。
// ─────────────────────────────────────────────────────────────

/// 章正文双指纹：首段 20 字 + 末段 20 字（去空白后取）。
class ChapterFingerprint {
  const ChapterFingerprint({required this.head, required this.tail});

  final String head;
  final String tail;

  /// 双指纹是否都出现在 [text] 里（两侧都先去空白再比：跨行/缩进不影响）。
  bool bothPresentIn(String text) => missingIn(text) == null;

  /// 缺的是哪一端（`null` = 两端都在；用于失败信息，别在用例里猜）。
  String? missingIn(String text) {
    final sq = text.replaceAll(RegExp(r'\s'), '');
    final noHead = !sq.contains(head);
    final noTail = !sq.contains(tail);
    if (noHead && noTail) return 'head+tail';
    if (noHead) return 'head';
    if (noTail) return 'tail';
    return null;
  }
}

/// 指纹长度（字）。
const int kChapterFingerprintChars = 20;

/// 从章正文取双指纹。文本过短（< 2 倍指纹）⇒ 首尾会重叠，取实际长度。
ChapterFingerprint chapterFingerprintOf(String chapterText) {
  final sq = chapterText.replaceAll(RegExp(r'\s'), '');
  final n = sq.length;
  final len = n < kChapterFingerprintChars * 2 ? n : kChapterFingerprintChars;
  if (len == 0) return const ChapterFingerprint(head: '', tail: '');
  return ChapterFingerprint(
    head: sq.substring(0, len),
    tail: sq.substring(n - len),
  );
}
