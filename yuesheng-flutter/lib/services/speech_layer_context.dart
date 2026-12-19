/// 陈述层 / 话语层文案构建器（T-20261219-18 / ADR-0025）
///
/// 两个函数都是**纯字符串构建**：无状态、无 IO、不改任何判据口径。
///
/// 为什么单独成一个文件（如实登记，不是审美选择）：门禁 5 的文件级判据对
/// 存量胖文件只给「+1%/批」容差（`diagnosis_committer.dart` 1349 → 容差 13、
/// `chat_context_builder.dart` 776 → 容差 7），两个构建器原落点一处 +16、
/// 一处 +28 均超容差 ⇒ 迁出为独立文案清单。**只搬位置，不改一个字**：
/// 输出文本与迁出前逐字节相同（R-1 判据兜底）。
library;

import 'conflict_detector.dart' show SpeechLayerObservation;
import 'observation_budget.dart';

/// 陈述层规则段（T-20261219-18 / ADR-0025）。
///
/// R-019：从 `DiagnosisCommitter.buildFactProtocolContext` 拆出，控制该函数
/// 行数 ≤ 50（拆前已 50 行，再加 1 行即红）。
String buildModalityRule() {
  return '- modality：narrator=叙述者视角直接交代的事实（默认，字段缺省即此层）；'
      'speech=某角色说出口的话；thought=某角色的内心活动。'
      '**台词与内心只进 speech/thought 并填 speaker，不得作为叙述者事实落库**——'
      '仅凭台词/内心才成立的信息（身份、籍贯、年龄、亲缘、经历、真实意图），'
      '一律 modality=speech|thought。\n'
      '- speaker：modality=speech|thought 时必填，填该句的说话人（与 characters[].name 同口径）；'
      'modality=narrator 时省略该字段，不填空串。\n';
}

/// 人物话语层提示段（T-20261219-18 / ADR-0025）。
///
/// 空表 ⇒ 返回 null（零成本：无观察项时**不产生**任何新消息/新段）。
/// 行形态与 F05 完全同形：`'- ${o.description}'`（F05 是 `'- ${c.description}'`）。
/// 与既有矛盾段（`buildConflictObservationsContext`）一字不交叉：本段只承载
/// 「自述↔档案」「自述↔自述」两类提示，**不是矛盾**。
String? buildSpeechLayerContext(List<SpeechLayerObservation> observations) {
  if (observations.isEmpty) return null;

  final budgeted = ObservationBudget.apply(
    observations.map((o) => '- ${o.description}').toList(),
    section: 'speech_layer',
  );
  if (budgeted.kept.isEmpty) return null;
  final notice = budgeted.dropped > 0
      ? '\n\n${ObservationBudget.truncationNotice(budgeted.dropped)}'
      : '';

  return '## 人物话语层提示（非矛盾）\n\n'
      '以下是「叙述者已交代」与「某角色说出口 / 心里想」之间的不一致。'
      '**这不是设定矛盾**——可能是角色撒谎、改口、认知有限或剧情反转。'
      '请不要判为错误、不要建议学员改正文；如需提及，用提问的方式：'
      '这里是有意让角色隐瞒，还是叙述者口径需要统一？\n\n'
      '${budgeted.kept.join('\n')}$notice';
}
