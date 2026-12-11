// ─────────────────────────────────────────────────────────────
// Editor 剧情层「可数事实」硬拦判据（`T-20261210-08` · 舰长 2026-12-10 定稿）
//
// 从 `editor_validator.dart` 拆出：判据本体独立成文件，避免主校验器文件体量
// 越过 R-019 的「存量 +1%/批」容差。对外仍由 `editor_validator.dart`
// re-export `hasCountableFact`，既有 import 路径不变。
// ─────────────────────────────────────────────────────────────

/// 数字 / 序数（`三次` / `第 3 章` / `两处` / `5 段`）。
final RegExp _kCountNumeral = RegExp(
  r'(第[0-9０-９一二三四五六七八九十百千]+[章次段处句回幕])'
  r'|([0-9０-９]{1,4}\s*[次处段句条个场层章人遍])'
  r'|([一二两三四五六七八九十百千]{1,3}[次处段句条个场层章人遍])'
  r'|(n\s*[次处段句条个场层章])',
  caseSensitive: false,
);

/// 位置分布词（`开头` / `中段` / `结尾` / `全章` / `每章` / `首章` / `前半`…）。
final RegExp _kPositionWord = RegExp(
  '开头|前段|中段|中部|中间|结尾|末尾|末段|全章|通篇|每章|各章|首章|前半|后半',
);

/// 跨章引用（`第 N 章` / `前 n 章`）。
final RegExp _kCrossChapter = RegExp(
  r'(第[0-9０-９一二三四五六七八九十百千]+章)|(前[0-9０-９一二三四五六七八九十百千两]+章)',
  caseSensitive: false,
);

/// 剧情层判据硬门槛：现象句是否带**可数事实**。
///
/// 可数事实只有三类（`T-20261210-08` §四）：次数 / 位置分布 / 跨章呼应。
/// 三选一命中即通过；都给不出 ⇒ `false`（该维本章视为无可判内容，**允许不报**，
/// 禁止用句子级特征填空）。
bool hasCountableFact(String phenomenon) {
  final text = phenomenon.trim();
  if (text.isEmpty) return false;
  return _kCountNumeral.hasMatch(text) ||
      _kPositionWord.hasMatch(text) ||
      _kCrossChapter.hasMatch(text);
}

/// 把现象句里的**可数事实词**逐个取出（顺序保留、去重）。
///
/// 用途：结论↔证据支撑判定（`T-20261211 队列5`）要逐条核「这句症候承诺的
/// 次数 / 位置 / 跨章呼应，引文里到底有没有」。与 [hasCountableFact] 同一个
/// 真源（同一组正则），避免「闸门放行的口径」与「核对用的口径」两套漂移。
List<String> countableFactTokens(String phenomenon) {
  final text = phenomenon.trim();
  if (text.isEmpty) return const [];
  final tokens = <String>{};
  for (final re in [_kCountNumeral, _kPositionWord, _kCrossChapter]) {
    for (final m in re.allMatches(text)) {
      final token = m.group(0)?.trim();
      if (token != null && token.isNotEmpty) tokens.add(token);
    }
  }
  return tokens.toList();
}
