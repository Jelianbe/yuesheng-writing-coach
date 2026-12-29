// ─────────────────────────────────────────────────────────────
// diagnosis_verdict_guard — V-02 R-009 判决句守卫（从 diagnosis_validator.dart 真分解）
//
// 口径（2026-12-28 晚）：与 V-01 同口径，守卫不改写 assistant 原话，
// 返回 text 与入参逐字相等；命中只记 NlFix(type:'V-02') 供观测。
// 不 import 宿主、防循环依赖；顶层函数 + 显式入参，API 面变更仅限本模块。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/contracts/diagnosis_capability.dart' show NlFix;

import '../config/shared_constants.dart'
    show DiagnosisLimits, diagnosisVerdictPhrases;

/// V-02b 全局量词：整篇/通篇/整体而言等「覆盖全篇」的措辞。
final RegExp _kGlobalQuantifier = RegExp(r'整篇|全文|通篇|全篇|整个(?:故事|章节|小说)?|整体而言');

/// V-02b 全局贬判词：须与 [_kGlobalQuantifier] 同句共现才拦（局部点评不算）。
/// 与 verdictDangerousWords 语义相近但不合并：后者对任一出现即拦（editor/teacher
/// hard-limit）；本表专司「全局定性」，且含 很差/不知所云/毫无逻辑 等前者没有的词。
final RegExp _kGlobalVerdict = RegExp(
  r'很差|太烂|平庸|失败|拖沓|空洞|毫无(?:亮点|逻辑|意义)|'
  r'完全(?:失败|不行|垮掉)|一无是处|不知所云|没救了',
);

/// V-02 R-009 判决句守卫（只记录、不改写）。
///
/// 逐句判两类（命中即记一条，宁漏勿伤）：
///   - V-02a 句首裸指令：trim 后以 diagnosisVerdictPhrases 之一开头
///     （引号包裹的教学例句句首是引号，天然豁免）；
///   - V-02b 全局定性：同句内 [_kGlobalQuantifier] 与 [_kGlobalVerdict] 共现。
({String text, List<NlFix> fixes}) applyVerdictSentenceGuard(String cleaned) {
  final fixes = <NlFix>[];
  final out = cleaned.splitMapJoin(
    RegExp(r'(?<=[。！？；\n])'),
    onMatch: (_) => '',
    onNonMatch: (sentence) {
      final tailMatch = RegExp(r'\s*$').firstMatch(sentence);
      final tail = tailMatch?.group(0) ?? '';
      final body = sentence.substring(0, sentence.length - tail.length);
      final trimmed = body.trim();
      String? phrase;
      for (final p in diagnosisVerdictPhrases) {
        if (trimmed.startsWith(p)) {
          phrase = p;
          break;
        }
      }
      final global =
          _kGlobalQuantifier.hasMatch(trimmed) &&
          _kGlobalVerdict.hasMatch(trimmed);
      if (phrase == null && !global) return sentence;

      final kind = phrase != null ? '句首指令' : '全局定性';
      final preview = trimmed.length > DiagnosisLimits.rewritePreviewLength
          ? '${trimmed.substring(0, DiagnosisLimits.rewritePreviewLength)}...'
          : trimmed;
      fixes.add(
        NlFix(
          type: 'V-02',
          original: preview,
          replacement: '[未改写·仅记录] kind=$kind',
        ),
      );
      assert(() {
        debugPrint('[V-02] 仅记录不改写 kind=$kind sentence=$preview');
        return true;
      }(), '[V-02] 记录项应原样透传句段');
      return sentence;
    },
  );
  return (text: out, fixes: fixes);
}
