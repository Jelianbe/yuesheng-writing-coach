// ─────────────────────────────────────────────────────────────
// evidence_ref — 证据**来源绑定**（`evidence {source, span}` 的本地实现）
//
// 为什么有这一层（`.ai/reports/2026-12-11-技术调研-引文校验与错位.md`）：
//   · 引文「在正文里」不等于「这条引文撑得住这条结论」（存在 ≠ 支持）；
//   · 把设定库实体当本章证据，不是编造，是 **context displacement**（语境错位）
//     —— 外部实测：grounding 之后编造降到几个百分点，剩余失败集中到
//     locator / misattribution / context displacement 三类，其中 53.6% 是
//     「引文作者都对，只有章/卷标错」；
//   · 两个最对口的开源工具（lodge-verbatim / misquote）都明说**管不了归属**
//     ⇒ 归属只能自己建。
//
// 本文件的口径（舰长 2026-12-11 批）：`source ∈ {chapter, outline, none}`。
//   · `chapter` —— 引文逐字落在**本章正文**里，可进剧情层；
//   · `outline` —— 引文落在**设定 / 大纲材料**里，**只能进设定一致性层**，
//     不得进本章剧情层（契约层，`T-20261211-*` 卡面「设定/剧情分流」）；
//   · `none` —— 两处都找不到 ⇒ 无据（既不是本章证据，也不是设定证据）。
//
// ★ 三条硬口径：
//   1. **span 由本地算出，不信模型自报**（Varity：LLM 自报 span 不可作
//      ground truth）。坐标来自 `foldWithOffsets`（与判据同一张折叠表）。
//   2. **不产生一轮 LLM 调用、不改 prompt、不改钉值**：来源在读取侧由文本判定
//      得出，`source` 是**推导值**而不是模型声明值。理由：改协议让模型自己报
//      `source` 要动 `kEditorObservationSkillContent`（2585 字符钉值）与 7 份
//      快照 —— 那是须报批的动作；推导不必报批且比自报更可信。
//   3. **未测 ≠ none**：没给正文 / 设定文本时返回 `untested` 分型（见
//      [EvidenceAttribution.measured]），不许把「没测过」读成「全是编的」。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/quote_verifier.dart';

/// 证据来源（契约层的四值）。
enum EvidenceSource {
  /// 本章正文（可进剧情层）。
  chapter,

  /// 跨章正文：引文落在**本书别的章节**正文里（T-20261215-02 读侧归属）。
  /// 跨章命中单列计数，不并入 none / unverified；既不是本章证据，也不是设定证据。
  crossChapter,

  /// 设定 / 大纲材料（只能进设定一致性层）。
  outline,

  /// 两处都找不到（无据，不上屏）。
  none,
}

/// 来源的稳定字符串码（进 payload / 落库 / 读数，不许在调用方各写一套）。
extension EvidenceSourceCode on EvidenceSource {
  String get code => switch (this) {
    EvidenceSource.chapter => 'chapter',
    EvidenceSource.crossChapter => 'cross_chapter',
    EvidenceSource.outline => 'outline',
    EvidenceSource.none => 'none',
  };
}

/// 把码解析回枚举（未知码 ⇒ [EvidenceSource.none]，缺键静默推默认是纪律债 4）。
EvidenceSource evidenceSourceFromCode(String? code) {
  return switch (code) {
    'chapter' => EvidenceSource.chapter,
    'cross_chapter' => EvidenceSource.crossChapter,
    'outline' => EvidenceSource.outline,
    _ => EvidenceSource.none,
  };
}

/// 单条证据的归属结果。
class EvidenceRef {
  const EvidenceRef({
    required this.text,
    required this.source,
    this.span,
    this.verdict,
  });

  /// 模型给的引文字符串（原样保留，供上屏）。
  final String text;

  final EvidenceSource source;

  /// 引文在**其来源材料**中的原文区间 `[start, end)`（未命中 / 未测 ⇒ null）。
  ///
  /// `source=outline` 时坐标是设定材料的坐标，**不是**本章坐标 —— 调用方
  /// 不得把两种坐标混用（这是「错位」最容易复发的地方）。
  final List<int>? span;

  /// 判据给出的四态（未判 ⇒ null）。
  final QuoteVerdict? verdict;

  bool get backed => source != EvidenceSource.none;

  Map<String, Object?> toJson() => {
    'text': text,
    'source': source.code,
    if (span != null) 'span': span,
    if (verdict != null) 'verdict': verdict!.code,
  };

  static EvidenceRef fromJson(Map<String, Object?> json) => EvidenceRef(
    text: (json['text'] as String?) ?? '',
    source: evidenceSourceFromCode(json['source'] as String?),
    span: (json['span'] as List?)?.map((e) => e as int).toList(),
    verdict: switch (json['verdict']) {
      'exact' => QuoteVerdict.exact,
      'same_words' => QuoteVerdict.sameWords,
      'altered' => QuoteVerdict.altered,
      'not_found' => QuoteVerdict.notFound,
      'skipped' => QuoteVerdict.skipped,
      _ => null,
    },
  );
}

/// 判定**一条**引文的来源与偏移。
///
/// 顺序是「本章 → 跨章 → 设定 → 无据」：本章优先，因为剧情层只认本章证据；
/// 一条引文同时出现在两处时按本章算（否则设定里的常见套话会把正文证据
/// 误判成设定证据 ⇒ 剧情层被自家设定挤空）。跨章排在本章之后、设定之前：
/// 跨章正文仍是正文，只是不在本章；先于设定材料，避免跨章命中被误读成
/// 语境错位（context displacement）。
///
/// [chapterText] / [outlineText] 为 null 或空白 = 该来源**未测**，不参与判定。
/// [otherChaptersText] 为别章正文列表（读侧预取，单次 `listChapters`）；
/// 不传 / 空 ⇒ 跨章判定与改前逐字行为一致。
EvidenceRef locateEvidence(
  String text, {
  String? chapterText,
  String? outlineText,
  List<String>? otherChaptersText,
}) {
  final raw = text.trim();
  if (raw.isEmpty) {
    return const EvidenceRef(text: '', source: EvidenceSource.none);
  }
  final sources = <(EvidenceSource, String?)>[
    (EvidenceSource.chapter, chapterText),
    for (final other in otherChaptersText ?? const <String>[])
      (EvidenceSource.crossChapter, other),
    (EvidenceSource.outline, outlineText),
  ];
  var skipped = false;
  for (final entry in sources) {
    final source = entry.$2;
    if (source == null || source.trim().isEmpty) continue;
    final check = checkQuote(raw, source);
    if (!check.inSource) {
      // 短引文跳过是判据口径，不是「编造」：按 skipped 回传，调用方据此分列。
      if (check.verdict == QuoteVerdict.skipped) skipped = true;
      continue;
    }
    return EvidenceRef(
      text: raw,
      source: entry.$1,
      span: _spanOf(raw, source, check),
      verdict: check.verdict,
    );
  }
  // 未命中：若所有来源都未测，verdict 留 null（未测 ≠ 编造）。
  final tested =
      (chapterText?.trim().isNotEmpty ?? false) ||
      (outlineText?.trim().isNotEmpty ?? false) ||
      (otherChaptersText?.any((t) => t.trim().isNotEmpty) ?? false);
  return EvidenceRef(
    text: raw,
    source: EvidenceSource.none,
    verdict: skipped
        ? QuoteVerdict.skipped
        : (tested ? QuoteVerdict.notFound : null),
  );
}

/// 原文区间：exact 直接用判据给的 span（原文坐标），其余走折叠坐标反查。
List<int>? _spanOf(String quote, String source, QuoteCheck check) {
  if (check.verdict == QuoteVerdict.exact && check.span != null) {
    return check.span;
  }
  final foldedSource = foldWithOffsets(source);
  final foldedQuote = normalizeForMatch(quote);
  if (foldedQuote.isEmpty) return null;
  final at = foldedSource.text.indexOf(foldedQuote);
  if (at < 0) return null;
  return foldedSource.spanOf(at, foldedQuote.length);
}

/// 一条观察（或一个症候）的**整组**证据归属。
///
/// 分组口径（与读侧门槛同一条纪律，2026-12-11 甲案·严格版修正）：
/// 1. 组内出现**真 `not_found`**（[unsupported] > 0）⇒ 整组 `none`（原口径不变）；
/// 2. 否则只要有 **≥1 条 ≥ [kQuoteMinChars] 字的 chapter 命中** ⇒ `chapter`；
/// 3. 否则（全是短引文、零长命中）⇒ `none`，条数记在 [shortSkipped] ——
///    这是「短引文不足以支撑」，**不是「无据」**。
///
/// 组内出现 `outline` 而其余为 `chapter` 时整组按 `outline` 处理（原口径不变）；
/// 出现 `crossChapter` 而其余为 `chapter`（仅跨章 / 本章+跨章混源）时整组按
/// `crossChapter` 单列：混源证据无法保证「本章剧情层里的每一句都出自本章」，
/// 宁可不上屏也不许混读。
class EvidenceAttribution {
  const EvidenceAttribution({
    required this.source,
    required this.refs,
    required this.measured,
    required this.chapterBacked,
    required this.outlineBacked,
    required this.unsupported,
    this.shortSkipped = 0,
    this.crossChapterBacked = 0,
  });

  /// 整组归属（`chapter` / `crossChapter` / `outline` / `none`）。
  final EvidenceSource source;

  final List<EvidenceRef> refs;

  /// 是否测过（两个来源至少给了一个）。false ⇒ 不下结论、调用方按「未测」处理。
  final bool measured;

  final int chapterBacked;
  final int outlineBacked;

  /// 跨章命中条数（T-20261215-02）：单列，不并入 chapter / outline / unsupported。
  final int crossChapterBacked;

  /// 真判为 `not_found` 的条数（**编造 / 错引**）。
  final int unsupported;

  /// 短引文（< [kQuoteMinChars] 字）被跳过的条数。
  ///
  /// 跳过是判据口径（防单字假阳性），**不是编造**：它单列在这里，不参与
  /// 整组否决（舰长 2026-12-11 甲案·严格版）。调用方据此区分「引文编了」
  /// 与「全是专名、短得不足以支撑」两种不同病。
  final int shortSkipped;

  bool get backed => source != EvidenceSource.none;
}

/// 组内各类引文计数（R-019 拆出：attributeEvidence 的计数段）。
class _EvidenceTally {
  int chapter = 0;
  int crossChapter = 0;
  int outline = 0;
  int unsupported = 0;
  int shortSkipped = 0;

  void add(EvidenceRef ref) {
    switch (ref.source) {
      case EvidenceSource.chapter:
        chapter++;
      case EvidenceSource.crossChapter:
        crossChapter++;
      case EvidenceSource.outline:
        outline++;
      case EvidenceSource.none:
        // 短引文跳过 ≠ 编造：单列计数，不参与整组否决。
        if (ref.verdict == QuoteVerdict.skipped) {
          shortSkipped++;
        } else {
          unsupported++;
        }
    }
  }
}

/// 整组归属判定（R-019 拆出：见 [EvidenceAttribution] 的三条口径）。
EvidenceSource _groupOf(
  List<EvidenceRef> refs,
  bool tested,
  _EvidenceTally tally,
) {
  if (!tested) return EvidenceSource.none;
  if (refs.isEmpty || tally.unsupported > 0) return EvidenceSource.none;
  // 混源 / 纯设定：都不许进本章剧情层（设定层另走）。
  if (tally.outline > 0) return EvidenceSource.outline;
  // 跨章命中（仅跨章 或 本章+跨章混源）：整组 crossChapter，不上本章剧情层。
  // 与 outline 混源同纪律——混源证据无法保证每一句出自本章，宁可单列也不许混读。
  if (tally.crossChapter > 0) return EvidenceSource.crossChapter;
  if (tally.chapter > 0) return EvidenceSource.chapter;
  // 全是短引文、零长命中：不足以支撑，按无据处理，但计数单列。
  return EvidenceSource.none;
}

/// 对一组引文做来源归属（见 [EvidenceAttribution] 的分组口径）。
EvidenceAttribution attributeEvidence(
  List<String> evidences, {
  String? chapterText,
  String? outlineText,
  List<String>? otherChaptersText,
}) {
  final refs = [
    for (final e in evidences)
      locateEvidence(
        e,
        chapterText: chapterText,
        outlineText: outlineText,
        otherChaptersText: otherChaptersText,
      ),
  ];
  final tested =
      (chapterText?.trim().isNotEmpty ?? false) ||
      (outlineText?.trim().isNotEmpty ?? false) ||
      (otherChaptersText?.any((t) => t.trim().isNotEmpty) ?? false);
  final tally = _EvidenceTally();
  refs.forEach(tally.add);
  return EvidenceAttribution(
    source: _groupOf(refs, tested, tally),
    refs: refs,
    measured: tested,
    chapterBacked: tally.chapter,
    outlineBacked: tally.outline,
    crossChapterBacked: tally.crossChapter,
    unsupported: tally.unsupported,
    shortSkipped: tally.shortSkipped,
  );
}
