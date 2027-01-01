// ─────────────────────────────────────────────────────────────
// teacher_verdict_context — teacher `natural_language` 判决词语境豁免
//
// 口径（2027-01-01）：`verdictDangerousWords` 里的「失败」「重写」在叙述
// 角色经历 / 写作动作时是自然用词；裸子串匹配会把教学轮降级为非教学轮
// （`T-20261224-13` AC3 实测 4/4 误杀）。仅当同句出现「对学员 / 学员文本
// 说话」的信号、或句首祈使时，才继续判为判决词；其余场合豁免。
// 不 import 宿主、防循环依赖；纯函数 + 显式入参，共享表一字不动。
// ─────────────────────────────────────────────────────────────

/// 需语境判定才生效的词（其余词维持裸子串拦截）。
const Set<String> kTeacherContextVerdictWords = {'失败', '重写'};

/// 句内「对学员 / 学员文本说话」的信号。
final RegExp _kLearnerAddress = RegExp(
  r'你|您|这段|这一章|这一节|这篇|这一稿|这一句|这几行|本章|这一处|此处',
);

final RegExp _kSentenceSplit = RegExp(r'[。！？；\n]');

/// 句首祈使：去空白后以该词起始，或「请 / 可以 / 试着」+ 该词。
bool _isImperative(String sentence, String word) {
  final s = sentence.trim();
  if (s.startsWith(word)) return true;
  return s.contains('请$word') || s.contains('可以$word') || s.contains('试着$word');
}

/// 命中词是否应豁免（true = 非判决用词，放行）。
bool isTeacherVerdictExcused(String word, String text) {
  if (!kTeacherContextVerdictWords.contains(word)) return false;
  for (final sentence in text.split(_kSentenceSplit)) {
    if (!sentence.contains(word)) continue;
    if (_isImperative(sentence, word)) return false;
    if (_kLearnerAddress.hasMatch(sentence)) return false;
  }
  return true;
}
