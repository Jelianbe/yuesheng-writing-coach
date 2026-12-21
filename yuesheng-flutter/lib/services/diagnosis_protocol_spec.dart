// ─────────────────────────────────────────────────────────────────────────
// C-1 第一步：DIAGNOSIS 帧协议字段的单一声明 + 派生渲染器。
//
// 本文件只做「字段清单 + 样例值 + 渲染派生」，**不接生产调用点**：
// 现网 `ChatService.kDiagnosisProtocolSuffix` 的旧渲染路径保持原样，
// 本批不替换、不接线；后续 parser / validator 可引用这里的键常量与枚举域。
//
// 等价判据在 `test/services/diagnosis_protocol_spec_diff_test.dart`：
// 渲染产物与现网样板段逐字符相同（长度 + 摘要双证），键集合与顺序逐个相等。
//
// 注意：本文件不 import `chat_service.dart`（会成环）；样例值逐字照抄现网样板，
// 漂移由差分测试兜住，不在此重复维护第二份协议说明。
// ─────────────────────────────────────────────────────────────────────────

/// 单个协议字段：[key] 为帧内键名，[sample] 为样板 JSON 中冒号后那段原值
/// （含引号 / 数组括号 / 中文说明），[required] 登记是否必填，
/// [enumDomain] 登记取值域（仅登记，不在此处做判定）。
class ProtocolField {
  final String key;
  final String sample;
  final bool required;
  final List<String>? enumDomain;

  const ProtocolField({
    required this.key,
    required this.sample,
    this.required = true,
    this.enumDomain,
  });
}

/// 症候对象字段（`syndromes` 数组元素，顺序与现网样板一致）。
const List<ProtocolField> kSyndromeFields = [
  ProtocolField(key: DiagnosisFields.syndromeId, sample: '"P001"'),
  ProtocolField(key: DiagnosisFields.name, sample: '"症候名称"'),
  ProtocolField(key: DiagnosisFields.severity, sample: '"L2"'),
  ProtocolField(key: DiagnosisFields.evidence, sample: '["原文片段"]'),
  ProtocolField(key: DiagnosisFields.explanation, sample: '"判定理由"'),
  ProtocolField(
    key: DiagnosisFields.readerImpact,
    sample: '"可选：对读者的影响"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.interventionValue,
    sample: '"high|medium|low（与 severity 独立，按干预价值三判据评定，缺省 low）"',
  ),
  ProtocolField(
    key: DiagnosisFields.formFactCount,
    sample: '"可选：整数（仅量形式症候，如 P002）"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.formStructure,
    sample: '"可选：expository|interruption|narrative（仅量形式症候）"',
    required: false,
  ),
];

/// 排除对象字段（`excluded` 数组元素，顺序与现网样板一致）。
const List<ProtocolField> kExcludedFields = [
  ProtocolField(key: DiagnosisFields.syndromeId, sample: '"P017"'),
  ProtocolField(
    key: DiagnosisFields.reason,
    sample: '"排除理由（可选）"',
    required: false,
  ),
];

/// 教学计划嵌套对象字段（`teaching_plan`，顺序与现网样板一致）。
const List<ProtocolField> kTeachingPlanFields = [
  ProtocolField(key: DiagnosisFields.currentTeachingFocusId, sample: '"P001"'),
  ProtocolField(
    key: DiagnosisFields.focusReason,
    sample: '"可选：为什么选它（一句话）"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.nextStep,
    sample: '"可选：识别出症候时的训练目标，如把情绪词换成具体动作（可观测：下一轮情绪词减少、细节增多）"',
    required: false,
  ),
];

/// 总评嵌套对象字段（`overall`，顺序与现网样板一致）。
const List<ProtocolField> kOverallFields = [
  ProtocolField(key: DiagnosisFields.verdict, sample: '"结构完整|基本完整|存在结构性缺口"'),
  ProtocolField(key: DiagnosisFields.reasons, sample: '["理由"]'),
  ProtocolField(key: DiagnosisFields.keep, sample: '"最值得保持的一点"'),
  ProtocolField(key: DiagnosisFields.priority, sample: '["先改项"]'),
  ProtocolField(key: DiagnosisFields.coverage, sample: '"基于已诊断 3/20 章"'),
];

/// `blocking_layer` 取值域（其余键无登记枚举域，记 null）。
const List<String> _kBlockingLayerDomain = [
  'cognitive',
  'text',
  'structure',
  'character',
  'plot',
  'none',
];

/// 顶层帧里的**嵌套组**键：其样板文本一律由对应子组渲染器派生，
/// [ProtocolField.sample] 必须为空串 —— 本文件不保存第二份嵌套样板文本。
///
/// 为什么写成硬约束：C-1 第一版把嵌套样板抄进 `sample` 当字面量，负控
/// 「改声明里的 `evidence`」时 prompt 没跟着变（子组渲染器变了、顶层仍取
/// 字面量）⇒ 单一真源是假的。顶层样板现在只由 [renderDiagnosisProtocolExample]
/// 拼装，嵌套文本一律来自 `renderSyndromesArray` / `renderExcludedArray` /
/// `renderTeachingPlanObject` / `renderOverallObject`。
const Set<String> kDiagnosisGroupKeys = {
  DiagnosisFields.syndromes,
  DiagnosisFields.excluded,
  DiagnosisFields.teachingPlan,
  DiagnosisFields.overall,
};

/// 顶层帧字段（顺序与现网样板一致）。嵌套组的 `sample` 为空串，
/// 文本由 [kDiagnosisGroupKeys] 对应的渲染器提供。
const List<ProtocolField> kDiagnosisTopFields = [
  ProtocolField(key: DiagnosisFields.syndromes, sample: ''),
  ProtocolField(key: DiagnosisFields.excluded, sample: ''),
  ProtocolField(key: DiagnosisFields.suggestedActions, sample: '["A009"]'),
  ProtocolField(key: DiagnosisFields.confidence, sample: '0.8'),
  ProtocolField(
    key: DiagnosisFields.rootCauseAnalysis,
    sample: '"根因（可选）"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.nextFocus,
    sample: '"下步焦点（可选）"',
    required: false,
  ),
  ProtocolField(key: DiagnosisFields.teachingPlan, sample: ''),
  // T-20261219-21（舰长 2026-12-21 批「按推荐走」后续 · 主体开工）：
  // 本章练习项 = 诊断时给出的 1-3 条可勾选、可执行、可核对的短句。
  // 插在 teaching_plan 与 feedback_summary 之间（卡面 §五 定死），
  // `overall` 仍由列表顺序保证末键。可选字段，与 `GoalDialog`（目标字数）**无关**：
  // 那是作品规划面的字数设定，本字段是诊断轮次给学员的练习项。
  ProtocolField(
    key: DiagnosisFields.currentGoals,
    sample: '["可选：本章练习项 1-3 条（短句、可执行、可核对）"]',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.feedbackSummary,
    sample: '"反馈总结（可选）"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.suggestedPhase,
    sample: '"阶段（可选）"',
    required: false,
  ),
  ProtocolField(
    key: DiagnosisFields.blockingLayer,
    sample:
        '"cognitive|text|structure|character|plot|none（必填枚举：本轮最高优先级卡点层；cognitive=作者对写作的理解本身有偏差）"',
    enumDomain: _kBlockingLayerDomain,
  ),
  ProtocolField(key: DiagnosisFields.overall, sample: ''),
];

/// 枚举域登记表：仅登记取值域，不做判定；未登记的键值为 null。
const Map<String, List<String>?> kDiagnosisEnumDomains = {
  DiagnosisFields.syndromeId: null,
  DiagnosisFields.name: null,
  DiagnosisFields.severity: null,
  DiagnosisFields.evidence: null,
  DiagnosisFields.explanation: null,
  DiagnosisFields.readerImpact: null,
  DiagnosisFields.interventionValue: null,
  DiagnosisFields.formFactCount: null,
  DiagnosisFields.formStructure: null,
  DiagnosisFields.reason: null,
  DiagnosisFields.currentTeachingFocusId: null,
  DiagnosisFields.focusReason: null,
  DiagnosisFields.nextStep: null,
  DiagnosisFields.verdict: null,
  DiagnosisFields.reasons: null,
  DiagnosisFields.keep: null,
  DiagnosisFields.priority: null,
  DiagnosisFields.coverage: null,
  DiagnosisFields.suggestedActions: null,
  DiagnosisFields.confidence: null,
  DiagnosisFields.rootCauseAnalysis: null,
  DiagnosisFields.nextFocus: null,
  DiagnosisFields.teachingPlan: null,
  DiagnosisFields.currentGoals: null,
  DiagnosisFields.feedbackSummary: null,
  DiagnosisFields.suggestedPhase: null,
  DiagnosisFields.blockingLayer: _kBlockingLayerDomain,
  DiagnosisFields.overall: null,
};

/// 各键名常量，供后续 parser / validator 引用；本步生产侧暂不使用。
abstract class DiagnosisFields {
  // 顶层
  static const String syndromes = 'syndromes';
  static const String excluded = 'excluded';
  static const String suggestedActions = 'suggested_actions';
  static const String confidence = 'confidence';
  static const String rootCauseAnalysis = 'root_cause_analysis';
  static const String nextFocus = 'next_focus';
  static const String teachingPlan = 'teaching_plan';

  /// T-20261219-21：本章练习项（1-3 条可勾选短句，可选）。与 `GoalDialog`
  /// 的「目标字数」是两件事，命名刻意不共用 `goal` 字根以外的语义。
  static const String currentGoals = 'current_goals';
  static const String feedbackSummary = 'feedback_summary';
  static const String suggestedPhase = 'suggested_phase';
  static const String blockingLayer = 'blocking_layer';
  static const String overall = 'overall';

  // 症候对象
  static const String syndromeId = 'syndrome_id';
  static const String name = 'name';
  static const String severity = 'severity';
  static const String evidence = 'evidence';
  static const String explanation = 'explanation';
  static const String readerImpact = 'reader_impact';
  static const String interventionValue = 'intervention_value';
  static const String formFactCount = 'form_fact_count';
  static const String formStructure = 'form_structure';

  // 排除对象
  static const String reason = 'reason';

  // 教学计划对象
  static const String currentTeachingFocusId = 'current_teaching_focus_id';
  static const String focusReason = 'focus_reason';
  static const String nextStep = 'next_step';

  // 总评对象
  static const String verdict = 'verdict';
  static const String reasons = 'reasons';
  static const String keep = 'keep';
  static const String priority = 'priority';
  static const String coverage = 'coverage';
}

/// 短名别名：供 parser / validator 在紧凑表达式里取键，避免长前缀造成无谓
/// 折行。右值就是 [DiagnosisFields] 声明本体，单一真源不变；改值必须先改
/// 声明，别名与声明的一致性由护栏测试逐条断言。
const String kSyndromesKey = DiagnosisFields.syndromes;
const String kExcludedKey = DiagnosisFields.excluded;
const String kSuggestedActionsKey = DiagnosisFields.suggestedActions;
const String kConfidenceKey = DiagnosisFields.confidence;
const String kRootCauseAnalysisKey = DiagnosisFields.rootCauseAnalysis;
const String kNextFocusKey = DiagnosisFields.nextFocus;
const String kTeachingPlanKey = DiagnosisFields.teachingPlan;
const String kCurrentGoalsKey = DiagnosisFields.currentGoals;
const String kFeedbackSummaryKey = DiagnosisFields.feedbackSummary;
const String kSuggestedPhaseKey = DiagnosisFields.suggestedPhase;
const String kBlockingLayerKey = DiagnosisFields.blockingLayer;
const String kOverallKey = DiagnosisFields.overall;
const String kSyndromeIdKey = DiagnosisFields.syndromeId;
const String kNameKey = DiagnosisFields.name;
const String kSeverityKey = DiagnosisFields.severity;
const String kEvidenceKey = DiagnosisFields.evidence;
const String kExplanationKey = DiagnosisFields.explanation;
const String kReaderImpactKey = DiagnosisFields.readerImpact;
const String kInterventionValueKey = DiagnosisFields.interventionValue;
const String kFormFactCountKey = DiagnosisFields.formFactCount;
const String kFormStructureKey = DiagnosisFields.formStructure;
const String kReasonKey = DiagnosisFields.reason;
const String kCurrentTeachingFocusIdKey =
    DiagnosisFields.currentTeachingFocusId;
const String kFocusReasonKey = DiagnosisFields.focusReason;
const String kNextStepKey = DiagnosisFields.nextStep;

/// 把一组字段渲染成一个 JSON 对象文本：键名加引号，值取 [ProtocolField.sample]，
/// 字段间用 `', '` 分隔（与现网样板同一份分隔符）。
String _renderObject(List<ProtocolField> fields) {
  final body = fields.map((f) => '"${f.key}": ${f.sample}').join(', ');
  return '{$body}';
}

/// 症候对象样板（由 [kSyndromeFields] 独立派生）。
String renderSyndromeObject() => _renderObject(kSyndromeFields);

/// 排除对象样板（由 [kExcludedFields] 独立派生）。
String renderExcludedObject() => _renderObject(kExcludedFields);

/// 教学计划对象样板（由 [kTeachingPlanFields] 独立派生）。
String renderTeachingPlanObject() => _renderObject(kTeachingPlanFields);

/// 总评对象样板（由 [kOverallFields] 独立派生）。
String renderOverallObject() => _renderObject(kOverallFields);

/// 症候数组样板：单个症候对象外包 `[ ]`。
String renderSyndromesArray() => '[${renderSyndromeObject()}]';

/// 排除数组样板：单个排除对象外包 `[ ]`。
String renderExcludedArray() => '[${renderExcludedObject()}]';

/// 顶层字段的样板文本：嵌套组走子组渲染器（唯一来源），其余取 `sample`。
///
/// 断言：嵌套组的 `sample` 必须为空串（由 [kDiagnosisGroupKeys] 约束，
/// 差分测试与护栏测试各查一遍），否则等于在同文件里存第二份嵌套样板。
String _sampleForTopField(ProtocolField f) {
  if (!kDiagnosisGroupKeys.contains(f.key)) return f.sample;
  return switch (f.key) {
    DiagnosisFields.syndromes => renderSyndromesArray(),
    DiagnosisFields.excluded => renderExcludedArray(),
    DiagnosisFields.teachingPlan => renderTeachingPlanObject(),
    DiagnosisFields.overall => renderOverallObject(),
    _ => throw StateError('嵌套组键未登记渲染器：${f.key}'),
  };
}

/// 渲染整段 DIAGNOSIS 样板 JSON：顶层对象字段间用 `', '` 分隔，
/// 顺序与现网样板一致；嵌套组文本由子组渲染器派生（见 [_sampleForTopField]）。
String renderDiagnosisProtocolExample() {
  final body = kDiagnosisTopFields
      .map((f) => '"${f.key}": ${_sampleForTopField(f)}')
      .join(', ');
  return '{$body}';
}
