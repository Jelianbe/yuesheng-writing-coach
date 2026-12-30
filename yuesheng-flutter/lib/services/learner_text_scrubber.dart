// ─────────────────────────────────────────────────────────────
// learner_text_scrubber — 学员可见文本的「内部编号」清洗（2026-12-30 真机实测补漏）
//
// 动因：LLM 产出的自由文本（如 `current_goals` 本章练习项）会把检索上下文里的
// 内部编号原样抄回句子里 —— 真机实测：`把P002的设定拆成3处动作或对话中透露…`
// 直接显示在摘要卡「本章练习项」上（见 outputs/device-batch/round-20261230）。
// 批 D 已清掉结构化字段里的编号，这条是自由文本侧的缝。
//
// 口径：
// · P 码 → 症候中文名（`syndromeNameFor`，查不到用「这个问题」兜底，绝不回显码）；
// · A/T 码 → 直接删除（动作/技法名不在本函数职责内，删码后不留空壳）；
// · 删除后整理多余空格；原文无码则原样返回（零改动，便于往返测试）。
// ─────────────────────────────────────────────────────────────

import '../types/syndrome_registry.dart';

final RegExp _kInternalId = RegExp(r'[PAT]\d{3}');
final RegExp _kMultiSpace = RegExp(r' {2,}');

/// 学员可见文本清洗：把内部编号替换成中文名或删除。
String scrubLearnerText(String raw) {
  if (!_kInternalId.hasMatch(raw)) return raw;
  final replaced = raw.replaceAllMapped(_kInternalId, (m) {
    final id = m.group(0)!;
    if (id.startsWith('P')) return syndromeNameFor(id) ?? '这个问题';
    return '';
  });
  return replaced.replaceAll(_kMultiSpace, ' ').trim();
}
