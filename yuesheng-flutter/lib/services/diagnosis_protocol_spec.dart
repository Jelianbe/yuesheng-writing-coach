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
  ProtocolField(key: 'syndrome_id', sample: '"P001"'),
  ProtocolField(key: 'name', sample: '"症候名称"'),
  ProtocolField(key: 'severity', sample: '"L2"'),
  ProtocolField(key: 'evidence', sample: '["原文片段"]'),
  ProtocolField(key: 'explanation', sample: '"判定理由"'),
  ProtocolField(key: 'reader_impact', sample: '"可选：对读者的影响"', required: false),
  ProtocolField(
    key: 'intervention_value',
    sample: '"high|medium|low（与 severity 独立，按干预价值三判据评定，缺省 low）"',
  ),
  ProtocolField(
    key: 'form_fact_count',
    sample: '"可选：整数（仅量形式症候，如 P002）"',
    required: false,
  ),
  ProtocolField(
    key: 'form_structure',
    sample: '"可选：expository|interruption|narrative（仅量形式症候）"',
    required: false,
  ),
];

/// 排除对象字段（`excluded` 数组元素，顺序与现网样板一致）。
const List<ProtocolField> kExcludedFields = [
  ProtocolField(key: 'syndrome_id', sample: '"P017"'),
  ProtocolField(key: 'reason', sample: '"排除理由（可选）"', required: false),
];

/// 教学计划嵌套对象字段（`teaching_plan`，顺序与现网样板一致）。
const List<ProtocolField> kTeachingPlanFields = [
  ProtocolField(key: 'current_teaching_focus_id', sample: '"P001"'),
  ProtocolField(
    key: 'focus_reason',
    sample: '"可选：为什么选它（一句话）"',
    required: false,
  ),
  ProtocolField(
    key: 'next_step',
    sample: '"可选：识别出症候时的训练目标，如把情绪词换成具体动作（可观测：下一轮情绪词减少、细节增多）"',
    required: false,
  ),
];

/// 总评嵌套对象字段（`overall`，顺序与现网样板一致）。
const List<ProtocolField> kOverallFields = [
  ProtocolField(key: 'verdict', sample: '"结构完整|基本完整|存在结构性缺口"'),
  ProtocolField(key: 'reasons', sample: '["理由"]'),
  ProtocolField(key: 'keep', sample: '"最值得保持的一点"'),
  ProtocolField(key: 'priority', sample: '["先改项"]'),
  ProtocolField(key: 'coverage', sample: '"基于已诊断 3/20 章"'),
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

/// 顶层帧字段（顺序、样例值与现网样板一致）。嵌套组的 [ProtocolField.sample]
/// 直接给出整段嵌套文本；其内部字段清单见上方四组，可由对应渲染器独立派生。
const List<ProtocolField> kDiagnosisTopFields = [
  ProtocolField(
    key: 'syndromes',
    sample:
        '[{"syndrome_id": "P001", "name": "症候名称", "severity": "L2", '
        '"evidence": ["原文片段"], "explanation": "判定理由", '
        '"reader_impact": "可选：对读者的影响", '
        '"intervention_value": "high|medium|low（与 severity 独立，按干预价值三判据评定，缺省 low）", '
        '"form_fact_count": "可选：整数（仅量形式症候，如 P002）", '
        '"form_structure": "可选：expository|interruption|narrative（仅量形式症候）"}]',
  ),
  ProtocolField(
    key: 'excluded',
    sample: '[{"syndrome_id": "P017", "reason": "排除理由（可选）"}]',
  ),
  ProtocolField(key: 'suggested_actions', sample: '["A009"]'),
  ProtocolField(key: 'confidence', sample: '0.8'),
  ProtocolField(
    key: 'root_cause_analysis',
    sample: '"根因（可选）"',
    required: false,
  ),
  ProtocolField(key: 'next_focus', sample: '"下步焦点（可选）"', required: false),
  ProtocolField(
    key: 'teaching_plan',
    sample:
        '{"current_teaching_focus_id": "P001", "focus_reason": "可选：为什么选它（一句话）", "next_step": "可选：识别出症候时的训练目标，如把情绪词换成具体动作（可观测：下一轮情绪词减少、细节增多）"}',
  ),
  ProtocolField(key: 'feedback_summary', sample: '"反馈总结（可选）"', required: false),
  ProtocolField(key: 'suggested_phase', sample: '"阶段（可选）"', required: false),
  ProtocolField(
    key: 'blocking_layer',
    sample:
        '"cognitive|text|structure|character|plot|none（必填枚举：本轮最高优先级卡点层；cognitive=作者对写作的理解本身有偏差）"',
    enumDomain: _kBlockingLayerDomain,
  ),
  ProtocolField(
    key: 'overall',
    sample:
        '{"verdict": "结构完整|基本完整|存在结构性缺口", "reasons": ["理由"], '
        '"keep": "最值得保持的一点", "priority": ["先改项"], "coverage": "基于已诊断 3/20 章"}',
  ),
];

/// 枚举域登记表：仅登记取值域，不做判定；未登记的键值为 null。
const Map<String, List<String>?> kDiagnosisEnumDomains = {
  'syndrome_id': null,
  'name': null,
  'severity': null,
  'evidence': null,
  'explanation': null,
  'reader_impact': null,
  'intervention_value': null,
  'form_fact_count': null,
  'form_structure': null,
  'reason': null,
  'current_teaching_focus_id': null,
  'focus_reason': null,
  'next_step': null,
  'verdict': null,
  'reasons': null,
  'keep': null,
  'priority': null,
  'coverage': null,
  'suggested_actions': null,
  'confidence': null,
  'root_cause_analysis': null,
  'next_focus': null,
  'teaching_plan': null,
  'feedback_summary': null,
  'suggested_phase': null,
  'blocking_layer': _kBlockingLayerDomain,
  'overall': null,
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

/// 渲染整段 DIAGNOSIS 样板 JSON：顶层对象字段间用 `', '` 分隔，
/// 顺序与现网样板一致；嵌套组文本取自顶层字段的 sample。
String renderDiagnosisProtocolExample() {
  final body = kDiagnosisTopFields
      .map((f) => '"${f.key}": ${f.sample}')
      .join(', ');
  return '{$body}';
}
