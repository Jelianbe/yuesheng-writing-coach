// ─────────────────────────────────────────────────────────────
// syndrome_quote_marking — G-18 第一步：诊断引文标记落库（乙案·并列键）
//
// 口径声明（本文件是键名与落库形态的单一定义处，其它文件不得另立键名）：
//   · 真源 = `quote_verifier.dart`：四态 / 归一化 / 短引文阈值 / 省略号分段
//     判定全部复用 [checkQuote]；本文件**不自建归一化、不自定阈值**，
//     也不反推条目判定（`segments` 只作复核明细，条目级 state 一律取整条
//     引文的 [checkQuote] 结果）。
//   · 三个并列键与 `evidence` 数组并列落库；`evidence` 一字不动、不重排、
//     不改类型。
//   · `cross_chapter`（跨章命中）本批**不产出**：只标本章基准是否命中。
//
// 落库形态（契约真源 = 设计稿 §3，舰长三项裁定：version=1 / 不去重 / 无 cross）：
//   "evidence_verification": [
//     {"index": 0, "state": "exact", "verified": true,
//      "chars": 19, "segments": null}
//   ],
//   "unverified_quotes": ["屋子里很静，静得能听见钟摆。"], // 空则整键省略
//   "quote_verification": {"version": 1, "source": "chapter",
//      "basis_chars": 4820, "skipped_short": 1}
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/data/repositories/diagnosis_input.dart';
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/quote_verifier.dart';
import 'package:writingcoach/types/teaching_types.dart';

// ── 键名常量（只在此处定义，读侧 helper 与落库面共用）─────────────

/// 条目级明细键：`[{index, state, verified, chars, segments}]`。
const String kEvidenceVerificationKey = 'evidence_verification';

/// 未命中引文原文串键（保持 evidence 原顺序，**不去重**）。
const String kUnverifiedQuotesKey = 'unverified_quotes';

/// 本轮基准正文读数键：`{version, source, basis_chars, skipped_short}`。
const String kQuoteVerificationKey = 'quote_verification';

/// 省略号族：与 `quote_verifier.dart` 的 `_kEllipsis` 同源，口径变更须同步。
final RegExp _kEllipsis = RegExp(r'……|…|\.\.\.');

/// 基准正文来源（落库值 `chapter` / `chapter_full`）。
enum QuoteBasisSource { chapter, chapterFull }

extension QuoteBasisSourceX on QuoteBasisSource {
  /// 落库字符串值。
  String get code => switch (this) {
    QuoteBasisSource.chapter => 'chapter',
    QuoteBasisSource.chapterFull => 'chapter_full',
  };
}

/// 回比基准正文。只允许 `chapterContent` / `chapterFullText` 两源；
/// 严禁拿用户提示词 `content` 兜底（两源闸见 [quoteBasisFromSources]）。
class QuoteBasis {
  const QuoteBasis({required this.text, required this.source});

  final String text;
  final QuoteBasisSource source;

  /// 基准是否可用：null 与空白都不算有正文（未测 ≠ 全假）。
  bool get usable => text.trim().isNotEmpty;
}

/// 两源闸：只允许本章正文 / 整章全文当回比基准；两者都没有 ⇒ null。
///
/// provenance 只在 service 侧可知：`materialText` 可能回落到用户提示词
/// `content`（「请诊断本章：《第一章》」），故本函数签名**不收 `content`**，
/// 由调用侧取两源传入。
QuoteBasis? quoteBasisFromSources({
  String? chapterContent,
  String? chapterFullText,
}) {
  if (chapterContent != null && chapterContent.trim().isNotEmpty) {
    return QuoteBasis(text: chapterContent, source: QuoteBasisSource.chapter);
  }
  if (chapterFullText != null && chapterFullText.trim().isNotEmpty) {
    return QuoteBasis(
      text: chapterFullText,
      source: QuoteBasisSource.chapterFull,
    );
  }
  return null;
}

/// 去空白字数（**非** quote_verifier 归一化长度，仅对账 / 复核用）。
int _nonWhitespaceChars(String s) => s.replaceAll(RegExp(r'\s'), '').length;

/// 省略号片段复核明细：引文含省略号且切出的非空段 ≥2 时，逐段给出
/// [checkQuote] 的 code；否则 null。片段判定仅供复核，**不反推条目 state**。
List<Map<String, String>>? _segmentsFor(String quote, String basisText) {
  if (!_kEllipsis.hasMatch(quote)) return null;
  final parts = quote
      .split(_kEllipsis)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.length < 2) return null;
  return parts
      .map((p) => {'state': checkQuote(p, basisText).verdict.code})
      .toList();
}

/// 对一轮诊断的症候列表做引文标记，追加三个并列键；`evidence` 原样保留。
///
/// 容错：syndrome 不是 Map、`evidence` 不是 List、元素不是 String ⇒ 跳过该条 /
/// 该元素，不抛异常；带非 String 元素的症候，其它合法引文照常标记。
/// 无正文（[basis] 为 null 或空白）⇒ 三个新键全不写。
List<Map<String, dynamic>> markQuoteVerification(
  List<Map<String, dynamic>> syndromes,
  QuoteBasis? basis,
) {
  // 无正文（回比基准为 null 或空白）⇒ 未测 ≠ 全假，三键全不写。
  if (basis == null || !basis.usable) return List.of(syndromes);

  final basisText = basis.text;
  final basisChars = _nonWhitespaceChars(basisText);
  return syndromes.map((raw) {
    final rawObject = raw as Object?;
    // 容错：syndrome 不是 Map<String, dynamic> ⇒ 该症候跳过，其它键原样保留。
    if (rawObject is! Map<String, dynamic>) return raw;
    final syndrome = Map<String, dynamic>.from(rawObject);
    _markOne(syndrome, basisText, basisChars, basis.source);
    return syndrome;
  }).toList();
}

/// 标记单个症候。无可用引文（`evidence` 缺失 / 全空串 / 元素全非 String）⇒
/// 三键全无（沿用现行口径：无 evidence 的行不标）。
void _markOne(
  Map<String, dynamic> syndrome,
  String basisText,
  int basisChars,
  QuoteBasisSource source,
) {
  final evidence = syndrome['evidence'];
  // 容错：evidence 不是 List ⇒ 该症候跳过。
  if (evidence is! List) return;

  final details = <Map<String, dynamic>>[];
  final unverified = <String>[];
  var skipped = 0;
  var tested = false;
  for (var j = 0; j < evidence.length; j++) {
    final element = evidence[j];
    // 容错：元素不是 String ⇒ 跳过；其它合法引文照常标记。
    if (element is! String) continue;
    final trimmed = element.trim();
    // 空白引文 ⇒ 不进分母、不写明细、不进 unverified_quotes。
    if (trimmed.isEmpty) continue;
    tested = true;

    final check = checkQuote(trimmed, basisText);
    if (check.verdict == QuoteVerdict.skipped) {
      skipped++;
      continue;
    }

    final verified = check.verdict.inSource;
    details.add(<String, dynamic>{
      'index': j,
      'state': check.verdict.code,
      'verified': verified,
      // 去空白字数（非归一化口径，仅复核用）。
      'chars': _nonWhitespaceChars(trimmed),
      'segments': _segmentsFor(trimmed, basisText),
    });
    if (!verified) unverified.add(element);
  }

  // 无可用引文 ⇒ 三键全无；短引文是非空 String，仍计 tested=true、写空明细。
  if (!tested) return;
  _writeMarkedKeys(syndrome, details, unverified, skipped, basisChars, source);
}

/// 落库三个并列键：条目明细 / 未命中原文串 / 本轮读数。
void _writeMarkedKeys(
  Map<String, dynamic> syndrome,
  List<Map<String, dynamic>> details,
  List<String> unverified,
  int skipped,
  int basisChars,
  QuoteBasisSource source,
) {
  syndrome[kEvidenceVerificationKey] = details;
  // 未命中为空则整个键省略（不去重：同一串出现两次就写两条，便于下标对账）。
  if (unverified.isNotEmpty) syndrome[kUnverifiedQuotesKey] = unverified;
  syndrome[kQuoteVerificationKey] = <String, dynamic>{
    'version': 1,
    'source': source.code,
    'basis_chars': basisChars,
    'skipped_short': skipped,
  };
}

// ── 读侧 helper（本批不消费，先集中导出）─────────────────────────

/// 读侧三态：键缺 ⇒ null；有明细且含 `verified=false` ⇒ false；全 true ⇒ true。
bool? isVerified(Map<String, dynamic> syndrome) {
  final detail = syndrome[kEvidenceVerificationKey];
  if (detail is! List) return null;
  bool? allTrue;
  for (final entry in detail) {
    if (entry is! Map) continue;
    final v = entry['verified'];
    if (v is! bool) continue;
    if (!v) return false;
    allTrue = true;
  }
  return allTrue;
}

/// 读侧：取未命中引文原文串（键缺 ⇒ 空列表）。
List<String> unverifiedQuotesOf(Map<String, dynamic> syndrome) {
  final list = syndrome[kUnverifiedQuotesKey];
  if (list is! List) return const [];
  return list.whereType<String>().toList();
}

/// 诊断落库输入构造（自 handler 的 `_buildDiagnosisInput` 搬运，字段 / 取值 / 注释
/// 一律照旧，唯一新增：syndromes 先过 [markQuoteVerification]）。
DiagnosisInput diagnosisInputForCommit({
  required String sessionId,
  required String messageId,
  required ParsedDiagnosis diagnosis,
  required String? refType,
  required String? refId,
  required bool isTeachingRound,
  required String? chapterText,
  required QuoteBasis? quoteBasis,
  required String? modelId,
  required String? temperatureTier,
}) {
  final marked = markQuoteVerification(
    diagnosis.syndromes.map((s) => s.toJson()).toList(),
    quoteBasis,
  );
  return DiagnosisInput(
    sessionId: sessionId,
    messageId: messageId,
    syndromes: marked,
    suggestedActions: diagnosis.suggestedActions,
    confidence: diagnosis.confidence,
    rootCauseAnalysis: diagnosis.rootCauseAnalysis,
    nextFocus: diagnosis.nextFocus,
    feedbackSummary: diagnosis.feedbackSummary,
    currentTeachingFocusId: diagnosis.currentTeachingFocusId,
    focusReason: diagnosis.focusReason,
    teachingMode: diagnosis.teachingMode?.value,
    targetRefType: refType,
    targetRefId: refId,
    isTeachingRound: isTeachingRound,
    chapterText: chapterText, // T-20261214-09 E1：只过内存，不落库/不加列/不进 prompt
    // ADR-0012（v50）：轮次级排除记录透传落库（ParsedDiagnosis.excluded 抄进 DiagnosisInput）。
    excluded: diagnosis.excluded,
    // v52（同指纹归组）：归因键。章哈希取**本轮实际送入的章正文**
    // （materialText）—— 归组要比的是「同一次测量」，输入变了就不是同一组。
    fingerprint: buildDiagnosisFingerprint(
      chapterText: chapterText,
      modelId: modelId,
      temperatureTier: temperatureTier,
    ),
  );
}
