// ─────────────────────────────────────────────────────────────
// 诊断块解析 — 复刻 services/diagnosis-parser.ts
// 从 AI 完整回复中提取 [YS_DIAGNOSIS]...[/YS_DIAGNOSIS] 块内的 JSON
// 纯函数，无副作用，不 throw
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import '../config/teaching_labels.dart' show kValidSeverities;
import '../types/teaching_types.dart';
import 'fact_parser.dart';
import 'outline_parser.dart';
import 'diagnosis_validator.dart';
import 'syndrome_id_pattern.dart';
import 'chat_training_parser.dart';
import 'decode_guard.dart';
import 'blocking_layer_gate.dart' show parseBlockingLayer;
import 'diagnosis_protocol_spec.dart';
import 'diagnosis_optional_field_reader.dart' show parseOptionalStringList;

export 'package:writingcoach/contracts/diagnosis_capability.dart';

/// 诊断块分隔符
const String kDiagnosisStart = '[YS_DIAGNOSIS]';
const String kDiagnosisEnd = '[/YS_DIAGNOSIS]';

/// 模型先验的 markdown 代码块包裹（ADR-C82：deepseek 系模型对诊断 JSON
/// 常输出 ```` ```diagnosis ```` 而非协议标记；解析器兼容，避免「输出了
/// 但解析失败」的静默丢失。协议真源仍以 [YS_DIAGNOSIS] 为准）。
const String kMarkdownDiagOpen = '```diagnosis';

/// 解析结果（DTO 已上移至 contracts/diagnosis_capability.dart）

/// 解析白名单 —— 枚举一致性（N19）的真源。
///
/// 2026-12-20（T-20261220-04 B3）收口：severity 白名单**不再在本文件另抄一份**，
/// 唯一真源 = `config/teaching_labels.dart` 的 `kValidSeverities`（与
/// `kSeverityLabels` 键集由 `test/services/severity_single_source_test.dart` 锁定）。
/// 其余三面（types 枚举 / DB CHECK / prompt 声明）的对齐纪律不变：
/// 改枚举、改 DB、改 prompt 需同步，别在业务代码里就地增删元素。

/// 教学阶段取值白名单（P 系）。与 TeachingPhase / DB CHECK / prompt 声明四向一致。
const List<String> kValidPhases = [
  'P0_ENGAGE',
  'P1_WORLD',
  'P2_PRACTICE_LOOP',
  'P3_TRAINING',
  'P4_REVIEW',
];

/// 零基础等级取值白名单（N 系）。与 BeginnerLevel / DB CHECK / prompt 声明四向一致。
const List<String> kValidBeginnerLevels = [
  'N0_ENGAGE',
  'N1_ELEMENTS',
  'N2_SCENE',
  'N3_DIAGNOSE',
  'N4_INDEPENDENT',
];
const List<String> _kValidTeachingModes = [
  'socratic',
  'mirror',
  'conflict',
  'direct',
];

/// 诊断块被拒原因码全集（ADR-C63，N1 / N26）。
///
/// 与下面 12 处 `return ParseResult(rejectReason: ...)` 一一对应。
/// `test/services/diagnosis_reject_reason_test.dart` 断言**每个码都可被触发**——
/// 新增静默点必须同时：① 在此登记 ② 补一条触发测试。
/// 少补任何一样，「静默点」就会重新出现而无人知晓（这正是 N26 的成因）。
const List<String> kDiagnosisRejectReasons = [
  'marker_end_missing', // 有开始标记无结束标记
  'json_decode_failed', // 块内不是合法 JSON
  'root_not_object', // 根不是 JSON 对象
  'syndromes_not_list', // syndromes 不是数组
  'syndrome_item_not_object', // syndromes[i] 不是对象
  'syndrome_id_not_string', // syndrome_id 不是字符串
  'syndrome_severity_invalid', // severity 不在 L1/L2/L3
  'syndrome_evidence_invalid', // evidence 不是数组（元素级非 String 见裁定 C，不再整块拒）
  'syndrome_explanation_not_string', // explanation 不是字符串
  'suggested_actions_invalid', // suggested_actions 不是字符串数组
  'confidence_invalid', // confidence 不是 0-1 数字
];

/// 非阻断观测码全集（ADR-C63，N26-B 组 / N5）。
///
/// 出现这些码时**整块仍然通过**，行为与无码时完全一致——
/// 它们标记的是「此前完全静默、但比整块丢弃更隐蔽」的情形。
const List<String> kDiagnosisParseNotes = [
  'phase_dropped', // suggested_phase 白名单未命中 → 阶段迁移不发生
  'beginner_level_dropped', // suggested_beginner_level 白名单未命中
  'teaching_mode_dropped', // teaching_mode 白名单未命中
  'syndrome_id_format', // syndrome_id 不是 P0xx 格式（N5，只观测不拦截）
  'overall_coverage_missing', // ADR-0006 H-3：overall 缺 coverage → 块作废
  'blocking_layer_dropped', // T-20261214-06：blocking_layer 出现但越界/非字符串 → 按 none
  'syndrome_evidence_element_dropped', // T-20261220-09 裁定C：evidence 非 String 元素逐条丢弃
  'syndrome_intervention_value_invalid', // W-19-A：intervention_value 越界/非字符串 → 按缺失（补登记）
  // 2026-12-25（回执 §二十六）：`name` 只是展示字段，注册表能按 `syndrome_id`
  // 反查真名。此前属整块拒 —— 一次畸形输出丢掉整张卡。16 跑实测触发 1 次（6.3%）。
  'syndrome_name_not_string', // name 非字符串 → 用注册表真名兜底，不整块拒
];

/// `syndrome_id` 的严格格式（N5）。
///
/// 取 [`kAnchoredSyndromeIdRe`]（`syndrome_id_pattern.dart`）的**锚定形态**，
/// 而非 `diagnosis_validator` 的宽松形态：
///   - 宽松那个是为「在正文里找泄漏的编号并替换」设计的
///     （`diagnosis_validator.dart` 的 V-03 回填），非锚定是它的正确形态；
///   - 而校验字段值必须锚定，否则 `hasMatch('XP003')` 也会命中
///     → 等于没校验。
/// 两者同源（同一份段声明），差异只在锚点。
final RegExp _kSyndromeIdRe = kAnchoredSyndromeIdRe;

/// 从完整回复文本中提取诊断 JSON
///
/// - 无标记 → displayContent = 原文，diagnosis = null
/// - 标记不完整/JSON 不合法/校验失败 → 降级
///
/// 降级时在 [ParseResult.rejectReason] 说明原因（ADR-C63）。
/// 本函数**仍是纯函数**——不写日志、不落库，只把原因交出去，
/// 由服务层（`chat_service.dart`）决定如何记录。这样既拿到可观测性，
/// 又不破坏本文件头「纯函数，无副作用，不 throw」的既有契约。
ParseResult parseDiagnosis(String rawText) {
  final startIndex = rawText.indexOf(kDiagnosisStart);
  if (startIndex == -1) return _parseMarkdownDiagnosis(rawText);

  final endIndex = rawText.indexOf(
    kDiagnosisEnd,
    startIndex + kDiagnosisStart.length,
  );
  final displayContent = _buildDisplayContent(rawText, startIndex, endIndex);

  if (endIndex == -1) {
    // ADR-C63：此前静默丢弃（无日志）。模型以为有反馈回路，实际没有
    // → 会一直填下去，每一轮都静默失败（N26「永久卡死而非抖动一次」）。
    return ParseResult(
      displayContent: displayContent,
      diagnosis: null,
      rejectReason: 'marker_end_missing',
    );
  }

  final jsonStr = rawText
      .substring(startIndex + kDiagnosisStart.length, endIndex)
      .trim();
  final decoded = _decodeJsonPayload(jsonStr);
  if (!decoded.ok) {
    return ParseResult(
      displayContent: displayContent,
      diagnosis: null,
      rejectReason: 'json_decode_failed',
    );
  }

  final outcome = _validateDiagnosis(decoded.value);
  return ParseResult(
    displayContent: displayContent,
    diagnosis: outcome.diagnosis,
    rejectReason: outcome.rejectReason,
    notes: outcome.notes,
  );
}

/// 展示文本的协议块剥离 —— **本文件全部展示文本构造点的单一真源**。
///
/// ADR-C105 §4.3 #5：此前各构造点各自内联 `stripFactBlock(stripOutlineBlock(x))`，
/// 且**全部漏** `[YS_TRAINING]`（`chat_training_parser.dart`）—— 而该协议块是
/// prompt（`skills_training_p3.dart:115-125`）要求模型在 FEEDBACK 子阶段输出的。
/// 遗漏后果：`parseDiagnosis(...).displayContent` 会把协议块的**原始 JSON**
/// 交给下游（落库 / 上屏），`[YS_TRAINING]` 因此对用户可见。
/// 收口后新增协议块只需改这一处（当前已含 OUTLINE / FACT / TRAINING）。
///
/// **不变量**：① 各剥离器只按各自标记截断、互不干扰 ⇒ 顺序无关；
/// ② 无对应标记时逐字节返回原文 ⇒ 对既有输入零行为变更；
/// ③ 刻意**不含** `[YS_DIAGNOSIS]` —— 诊断块自身的定位与剥离由调用点按
/// start/end 区间完成，此处不可越权。
String _stripDisplayBlocks(String rawText) {
  var cleaned = stripOutlineBlock(rawText);
  cleaned = stripFactBlock(cleaned);
  cleaned = stripTrainingBlock(cleaned);
  return cleaned;
}

/// 组装展示文本：prefix/suffix 各自剥离协议块（R-019 拆出）。
String _buildDisplayContent(String rawText, int startIndex, int endIndex) {
  // 批次6（6.12 V8）：prefix 同样剥 ENTITY/FACT 协议块（FACT 块出现在
  // 诊断块之前等顺序错乱场景不泄漏原始 JSON）
  final prefix = _stripDisplayBlocks(
    rawText.substring(0, startIndex),
  ).trimRight();

  // 批次74：suffix 也做大纲协议块剥离（AI 常把 YS_ENTITY 放诊断块之后、自然语言之前）
  // 批次6（6.12 V8）：suffix 同步剥 FACT 块
  final suffix = endIndex == -1
      ? ''
      : _stripDisplayBlocks(
          rawText.substring(endIndex + kDiagnosisEnd.length),
        ).trimLeft();

  return _concatDiagnosisDisplay(prefix, suffix);
}

/// ADR-C82：无协议标记时兼容模型先验的 markdown 代码块包裹
///（```` ```diagnosis ```` ... ```` ``` ````）。模型在长历史对话下常输出
/// 该形态而非 [YS_DIAGNOSIS]，此前解析失败导致诊断卡静默不触发。
/// 无块或载荷非法时回退 [ParseResult.diagnosis] = null（R-019 拆出）。
ParseResult _parseMarkdownDiagnosis(String rawText) {
  final mdStart = rawText.indexOf(kMarkdownDiagOpen);
  if (mdStart == -1) return _parseNoMarker(rawText);
  final mdEnd = rawText.indexOf('```', mdStart + kMarkdownDiagOpen.length);
  if (mdEnd == -1) return _parseNoMarker(rawText);
  final mdJson = rawText
      .substring(mdStart + kMarkdownDiagOpen.length, mdEnd)
      .trim();
  final mdDecoded = _decodeJsonPayload(mdJson);
  if (mdDecoded.ok && mdDecoded.value is Map<String, dynamic>) {
    final outcome = _validateDiagnosis(mdDecoded.value);
    return ParseResult(
      displayContent: _buildMarkdownDisplay(rawText, mdStart, mdEnd),
      diagnosis: outcome.diagnosis,
      rejectReason: outcome.rejectReason,
      notes: outcome.notes,
    );
  }
  // 载荷非法 → 仍剥离代码块（不泄漏原始 JSON），诊断为 null。
  return ParseResult(
    displayContent: _stripDisplayBlocks(
      _buildMarkdownDisplay(rawText, mdStart, mdEnd),
    ),
    diagnosis: null,
  );
}

/// 无诊断块：仅剥离协议块后返回（批次74/6 契约）。
ParseResult _parseNoMarker(String rawText) {
  // 批次74：无诊断块也要保证大纲协议块被剥离，避免 100% 非诊断路径出现协议 JSON
  // 批次6（6.12 V8）：FACT 协议块同样剥离（顺序错乱/无诊断时均不泄漏）
  // ADR-C105：TRAINING 协议块同属剥离面（本文件唯一收口点见 _stripDisplayBlocks）
  return ParseResult(
    displayContent: _stripDisplayBlocks(rawText),
    diagnosis: null,
  );
}

/// 组装 markdown 包裹诊断块的展示文本（ADR-C82）：剥掉代码块本身，
/// 保留前后自然语言，与 [YS_DIAGNOSIS] 路径的展示语义一致。
String _buildMarkdownDisplay(String rawText, int mdStart, int mdEnd) {
  final prefix = _stripDisplayBlocks(rawText.substring(0, mdStart)).trimRight();
  final suffix = _stripDisplayBlocks(
    rawText.substring(mdEnd + '```'.length),
  ).trimLeft();
  return _concatDiagnosisDisplay(prefix, suffix);
}

/// JSON 载荷安全解码：成功/失败用 record 区分（JSON 值本身可为 null）。
({dynamic value, bool ok}) _decodeJsonPayload(String jsonStr) {
  try {
    return (value: jsonDecode(jsonStr), ok: true);
  } catch (_) {
    return (value: null, ok: false);
  }
}

String _concatDiagnosisDisplay(String prefix, String suffix) {
  if (prefix.isEmpty) return suffix;
  if (suffix.isEmpty) return prefix;
  final pEnd = prefix.endsWith('\n');
  final sStart = suffix.startsWith('\n');
  if (pEnd && sStart) return '$prefix$suffix';
  if (pEnd || sStart) return '$prefix$suffix';
  return '$prefix\n\n$suffix';
}

/// 字段白名单校验的结果（ADR-C63）。
///
/// 改造前 `_validateDiagnosis` 直接返回 `ParsedDiagnosis?`，被拒原因随之丢失——
/// 这正是 N1 / N26「查不到根因」的成因。现在改为返回「结果 + 原因码」，
/// 原因经 `ParseResult.rejectReason` 上浮到服务层日志。
///
/// **纯附加**：[diagnosis] 的取值在任何输入下都与改造前一致（零行为变更）。
class _DiagnosisValidation {
  /// 通过时的诊断结果；被拒时为 null。
  final ParsedDiagnosis? diagnosis;

  /// 被拒原因码（null = 通过）。取值见 [kDiagnosisRejectReasons]。
  final String? rejectReason;

  /// 非阻断观测码。取值见 [kDiagnosisParseNotes]。
  final List<String> notes;

  const _DiagnosisValidation.reject(String reason)
    : diagnosis = null,
      rejectReason = reason,
      notes = const <String>[];

  _DiagnosisValidation.ok(this.diagnosis, List<String> collectedNotes)
    : rejectReason = null,
      notes = List<String>.unmodifiable(collectedNotes);
}

/// 可选文本字段解析结果（R-019 拆出）。
typedef _OptionalTextFields = ({
  String? rootCauseAnalysis,
  String? nextFocus,
  String? feedbackSummary,
});

/// 白名单守卫字段解析结果（R-019 拆出）。
typedef _WhitelistFields = ({
  TeachingPhase? suggestedPhase,
  BeginnerLevel? suggestedBeginnerLevel,
  TeachingMode? teachingMode,
});

/// teaching_plan 子块解析结果（R-019 拆出）。
typedef _TeachingPlanFields = ({
  String? currentTeachingFocusId,
  String? focusReason,
  String? teachingPlanNextStep,
});

/// W-19-A：intervention_value 可选字段解析（抽出为顶层纯函数，R-019）。
///
/// 档位合法（high/medium/low）→ 透传；越界/非字符串 → null 并记 note
/// （观测不拦截，对齐 N5「格式只观测不拦截」同款纪律）。
String? _parseInterventionValue(Map<String, dynamic> s, List<String> notes) {
  final raw = s[kInterventionValueKey];
  final normalized = normalizeInterventionValue(raw);
  if (raw != null && normalized == null) {
    notes.add('syndrome_intervention_value_invalid');
  }
  return normalized;
}

/// 校验 syndromes 数组，命中则填充 [out]，非阻断观测写入 [notes]。
///
/// 返回原因码（null = 通过）。
///
/// 从 `_validateDiagnosis` 抽出的理由：这一段内聚（只管 syndromes），
/// 且含 6 个拒绝点，是全部静默点里最密的一处。为 R-019 服务，
/// 但**不声称已合规**——`_validateDiagnosis` 抽取后仍超 50 行，
/// 如实登记为残留债务（ADR-C63 §4.1）。
String? _validateSyndromes(
  dynamic raw,
  List<Syndrome> out,
  List<String> notes,
) {
  if (raw is! List) return 'syndromes_not_list';
  for (final s in raw) {
    if (s is! Map<String, dynamic>) return 'syndrome_item_not_object';
    final syndromeId = s[kSyndromeIdKey];
    final name = s[kNameKey];
    final severity = s[kSeverityKey];
    final evidence = s[kEvidenceKey];
    final explanation = s[kExplanationKey];
    if (syndromeId is! String) return 'syndrome_id_not_string';
    // 2026-12-25（回执 §二十六）：`name` 不再整块拒 —— 它只是展示字段，
    // `canonicalSyndromeName` 本就按 id 从注册表反查真名。16 跑实测触发率 6.3%。
    if (name is! String) notes.add('syndrome_name_not_string');
    if (severity is! String || !kValidSeverities.contains(severity)) {
      return 'syndrome_severity_invalid';
    }
    // T-20261220-09 裁定C：容器判据不变（非 List 仍整块拒）；元素级非 String
    // 不再整块拒——逐条丢弃该元素并留痕（每元素 1 条 note），其余症候照常出卡，
    // 与 validator 侧（element 过滤 + _collectSyndromeDrifts 留痕）同判据。
    if (evidence is! List) return 'syndrome_evidence_invalid';
    for (final e in evidence) {
      if (e is! String) notes.add('syndrome_evidence_element_dropped');
    }
    if (explanation is! String) return 'syndrome_explanation_not_string';

    // N5：格式**只观测不拦截**（ADR-C63 §3.2）。
    // 拦截会让整块诊断被丢弃，反而放大「输出了但不落库」——
    // 与本次要解决的问题同向恶化。先测量发生率，再决定是否升级为拦截。
    if (!_kSyndromeIdRe.hasMatch(syndromeId)) {
      notes.add('syndrome_id_format');
    }

    out.add(_syndromeFromValidated(s, notes));
  }
  return null;
}

/// 已通过 [_validateSyndromes] 校验的 syndrome map → [Syndrome]。
///
/// R-019 清偿（T-20261021-01）：形态两字段透传接入后
/// [_validateSyndromes] 从 50 行涨到 57 行超阈值 ⇒ 构造段内聚拆出
/// （与 W-49 `_buildTailSlots` 同型的 spread 化清偿，非伪拆分）。
///
/// 前置保证（调用方已逐字段校验，故此处 cast 安全）：
/// `syndrome_id`/`explanation` 为 String、`severity` ∈
/// `kValidSeverities`、`evidence` 为 `List`（非 String 元素已在
/// [_validateSyndromes] 逐条丢弃并留痕，故此处 `whereType<String>()` 不再有损）。
///
/// 例外（2026-12-25，回执 §二十六）：`name` 可能不是 String，由
/// [canonicalSyndromeName] 安全读取并按注册表兜底，本层不 cast。
Syndrome _syndromeFromValidated(Map<String, dynamic> s, List<String> notes) {
  return Syndrome(
    syndromeId: s[kSyndromeIdKey] as String,
    name: canonicalSyndromeName(s, notes),
    severity: Severity.fromString(s[kSeverityKey] as String)!,
    evidence: (s[kEvidenceKey] as List).whereType<String>().toList(),
    explanation: s[kExplanationKey] as String,
    // N40：原为 `as String?` 硬 cast，模型填非字符串即抛 TypeError。
    // 改成安全读取——非 String 一律当缺失，与其余可选字段的处理一致。
    readerImpact: s[kReaderImpactKey] is String
        ? s[kReaderImpactKey] as String
        : null,
    interventionValue: _parseInterventionValue(s, notes),
    // W-15-B：跨块因果缺口标记（引导 LLM 自标），此处只透传，非 bool 按缺失。
    pendingContext: normalizePendingContext(s['pending_context']),
    // T-20261021-01（治理续批第二批）：形态两要素透传。此前手写构造
    // 未传这两字段 ⇒ 恒为 null——Syndrome.fromJson 其实读得到，但生产链
    // 走本构造不走 fromJson ⇒ 字段被静默丢弃（卡 §2.2 断点）。
    // 归一化复用 teaching_types.dart 既有函数（唯一定义源纪律，不新建
    // 逻辑）；非法值（负数/非数值/越界枚举）按缺失处理，不静默纠偏。
    formFactCount: normalizeFormFactCount(s[kFormFactCountKey]),
    formStructure: normalizeFormStructure(s[kFormStructureKey]),
  );
}

/// 字段白名单校验。
///
/// 与改造前的差异只有一件事：**被拒时说明原因**。
/// [ParsedDiagnosis] 的取值在任何输入下都与改造前一致（零行为变更）。
_DiagnosisValidation _validateDiagnosis(dynamic raw) {
  if (raw is! Map<String, dynamic>) {
    return const _DiagnosisValidation.reject('root_not_object');
  }
  final obj = raw, notes = <String>[];

  final syndromes = <Syndrome>[];
  final syndromeErr = _validateSyndromes(obj[kSyndromesKey], syndromes, notes);
  if (syndromeErr != null) return _DiagnosisValidation.reject(syndromeErr);

  final suggestedActions = _validateStringList(obj[kSuggestedActionsKey]);
  if (suggestedActions == null) {
    return const _DiagnosisValidation.reject('suggested_actions_invalid');
  }

  // ★ §1-20 / 活性审查 D1（§4-215 裁7②）：confidence 降级可选，校验拆出（R-019）。
  final confidenceResult = _validateConfidence(obj[kConfidenceKey]);
  if (confidenceResult.err != null) {
    return _DiagnosisValidation.reject(confidenceResult.err!);
  }

  // 可选字段（R-019 拆出：文本 / 白名单守卫 / teaching_plan / style_profile）
  final texts = _parseOptionalTextFields(obj);
  final whitelist = _parseWhitelistFields(obj, notes);
  final plan = _parseTeachingPlan(obj, syndromes, notes);
  final styleProfile = _parseStyleProfile(obj);
  final overall = _parseOverall(obj, notes); // ADR-0006：H-3 判据在 helper 内落地
  // T-20261024-05 批2：轮次级排除列表（R-019 拆出 _parseExcludedList，同型三件套）
  final excluded = _parseExcludedList(obj);
  final blockingLayer = parseBlockingLayer(obj[kBlockingLayerKey], notes);
  final finalNextFocus = texts.nextFocus ?? plan.teachingPlanNextStep;
  notes.addAll(validateNextFocusWarnings(syndromes, texts.nextFocus));
  return _DiagnosisValidation.ok(
    _buildParsedDiagnosis(
      syndromes,
      suggestedActions,
      confidenceResult.value,
      texts,
      finalNextFocus,
      whitelist,
      plan,
      styleProfile,
      overall,
      excluded,
      blockingLayer,
      parseOptionalStringList(obj, kCurrentGoalsKey),
    ),
    notes,
  );
}

/// §1-20 / 活性审查 D1（§4-215 裁7②）：模型自报 confidence 已废除（禁止重新引入），
/// 自 2026-10-18 起降级为**可选**：缺失 ⇒ 缺省 0.0（与 DB 列默认一致）；
/// 给了但越界（<0 或 >1）/ 非数字仍拒（confidence_invalid）——
/// 放宽只对「缺失」生效，不放过「坏值」；旧格式（带）与新格式（不带）均合法。
({String? err, double value}) _validateConfidence(dynamic raw) {
  if (raw == null) return (err: null, value: 0.0);
  if (raw is! num || raw < 0 || raw > 1) {
    return (err: 'confidence_invalid', value: 0.0);
  }
  return (err: null, value: raw.toDouble());
}

/// T-20261024-05 批2：轮次级排除列表安全读（R-019 从 `_validateDiagnosis` 拆出）。
///
/// 与 reader_impact / teaching_plan 同型三件套：null / 非 List 按缺失 ⇒ const []；
/// 元素类型守卫（非 Map 丢弃）；syndrome_id / reason 非 String 按空串。纯读无副作用。
///
/// 撤销改道三字段（T-20261031-12）：由 [ParsedExclusion.fromJson] 读入并净化
/// ——**失配即丢该字段**、不丢整条排除记录（merge 面不留痕：留痕由分片侧写进
/// note description）。本函数只做「读」，与分片侧同一套净化口径。
List<ParsedExclusion> _parseExcludedList(Map<String, dynamic> obj) {
  final raw = obj[kExcludedKey];
  if (raw is! List) return const <ParsedExclusion>[];
  return raw
      .whereType<Map<String, dynamic>>()
      .map((e) => ParsedExclusion.fromJson(e))
      .toList();
}

/// 必填 string[] 校验（R-019 从 `_validateDiagnosis` 拆出）。非 List / 含非 String
/// 元素 ⇒ 返回 null（调用方按 reject 处理）；通过 ⇒ 强转 List\<String\>。
List<String>? _validateStringList(dynamic raw) {
  if (raw is! List || raw.any((a) => a is! String)) return null;
  return raw.cast<String>();
}

/// 组装 ParsedDiagnosis（R-019 拆出，纯装配无逻辑）。
ParsedDiagnosis _buildParsedDiagnosis(
  List<Syndrome> syndromes,
  List<String> suggestedActions,
  num confidence,
  _OptionalTextFields texts,
  String? finalNextFocus,
  _WhitelistFields whitelist,
  _TeachingPlanFields plan,
  WritingStyleProfile? styleProfile,
  OverallDiagnosis? overall,
  List<ParsedExclusion> excluded,
  String blockingLayer,
  List<String>? currentGoals,
) {
  return ParsedDiagnosis(
    syndromes: syndromes,
    suggestedActions: suggestedActions,
    confidence: confidence.toDouble(),
    rootCauseAnalysis: texts.rootCauseAnalysis,
    nextFocus: finalNextFocus,
    feedbackSummary: texts.feedbackSummary,
    currentGoals: currentGoals,
    suggestedPhase: whitelist.suggestedPhase,
    suggestedBeginnerLevel: whitelist.suggestedBeginnerLevel,
    teachingMode: whitelist.teachingMode,
    currentTeachingFocusId: plan.currentTeachingFocusId,
    focusReason: plan.focusReason,
    styleProfile: styleProfile,
    overall: overall,
    excluded: excluded,
    blockingLayer: blockingLayer,
  );
}

/// 解析可选文本字段（root_cause_analysis / next_focus / feedback_summary，R-019 拆出）。
_OptionalTextFields _parseOptionalTextFields(Map<String, dynamic> obj) {
  String? rootCauseAnalysis;
  final rca = obj[kRootCauseAnalysisKey];
  if (rca is String) rootCauseAnalysis = rca;

  String? nextFocus;
  final nf = obj[kNextFocusKey];
  if (nf is String) nextFocus = nf;

  String? feedbackSummary;
  final fs = obj[kFeedbackSummaryKey];
  if (fs is String) feedbackSummary = fs;
  return (
    rootCauseAnalysis: rootCauseAnalysis,
    nextFocus: nextFocus,
    feedbackSummary: feedbackSummary,
  );
}

/// 解析白名单守卫字段（R-019 拆出）。
/// 白名单未命中时整块仍通过、字段变 null（N26 B 组形态，R-019 拆出）。
_WhitelistFields _parseWhitelistFields(
  Map<String, dynamic> obj,
  List<String> notes,
) {
  TeachingPhase? suggestedPhase;
  final sp = obj[kSuggestedPhaseKey];
  if (sp is String && kValidPhases.contains(sp)) {
    suggestedPhase = TeachingPhase.fromString(sp);
  } else if (sp != null) {
    notes.add('phase_dropped');
  }

  BeginnerLevel? suggestedBeginnerLevel;
  final sbl = obj['suggested_beginner_level'];
  if (sbl is String && kValidBeginnerLevels.contains(sbl)) {
    suggestedBeginnerLevel = BeginnerLevel.fromString(sbl);
  } else if (sbl != null) {
    notes.add('beginner_level_dropped');
  }

  TeachingMode? teachingMode;
  final tm = obj['teaching_mode'];
  if (tm is String && _kValidTeachingModes.contains(tm)) {
    teachingMode = TeachingMode.fromString(tm);
  } else if (tm != null) {
    notes.add('teaching_mode_dropped');
  }
  return (
    suggestedPhase: suggestedPhase,
    suggestedBeginnerLevel: suggestedBeginnerLevel,
    teachingMode: teachingMode,
  );
}

/// 解析 teaching_plan 子块（设计 5.8.4 兼容性策略，R-019 拆出）。
_TeachingPlanFields _parseTeachingPlan(
  Map<String, dynamic> obj,
  List<Syndrome> syndromes,
  List<String> notes,
) {
  final teachingPlan = obj[kTeachingPlanKey];
  if (teachingPlan is! Map<String, dynamic>) {
    return (
      currentTeachingFocusId: null,
      focusReason: null,
      teachingPlanNextStep: null,
    );
  }
  String? currentTeachingFocusId;
  final ctf = teachingPlan[kCurrentTeachingFocusIdKey];
  if (ctf is String) {
    // N3-a（ADR-C65）：越界 id 置 null → 走 focus-resolver fallback。
    // 为什么必须拦：越界 id 会绕过诊断锁定。落库后下轮
    // getLatestTeachingFocus 取出它，focus-resolver 校验 1「在池中」只看
    // active_problem 池——而 commitDiagnosis 已把本轮症候 UPSERT 进池，
    // 校验先于落库不成立，拦不住。详见 ADR-C65 §3.3。
    if (syndromes.any((s) => s.syndromeId == ctf)) {
      currentTeachingFocusId = ctf;
    } else {
      notes.add('focus_not_in_syndromes');
    }
  }

  String? focusReason;
  final fr = teachingPlan[kFocusReasonKey];
  if (fr is String) focusReason = fr;

  String? teachingPlanNextStep;
  final ns = teachingPlan[kNextStepKey];
  if (ns is String) teachingPlanNextStep = ns;
  return (
    currentTeachingFocusId: currentTeachingFocusId,
    focusReason: focusReason,
    teachingPlanNextStep: teachingPlanNextStep,
  );
}

/// 解析 style_profile（批次53，缺失/非法不阻断诊断，R-019 拆出）。
WritingStyleProfile? _parseStyleProfile(Map<String, dynamic> obj) {
  final styleRaw = obj['style_profile'];
  if (styleRaw is! Map<String, dynamic>) return null;
  try {
    return WritingStyleProfile.fromJson(styleRaw);
  } catch (e, st) {
    logDecodeFailure(
      field: 'styleProfile',
      error: e,
      stack: st,
      category: 'api',
    );
    return null; // 缺 summary 等非法结构 → 忽略
  }
}

/// 解析整体判定（ADR-0006）。
///
/// H-3 判据在**本函数内**落地（调用方只一行）：overall 存在但 coverage
/// 缺失/空串、或 verdict 非三档 ⇒ 返回 null 并记观测码
/// `overall_coverage_missing`——整块诊断仍通过（overall 是可选增强字段，
/// 为它丢弃整块会把「症候照常报」拖成「什么都不报」，同 N5 只观测不拦截）。
///
/// **为何不整块 reject**：同 style_profile 降级形态。
OverallDiagnosis? _parseOverall(Map<String, dynamic> obj, List<String> notes) {
  final raw = obj[kOverallKey];
  if (raw is! Map<String, dynamic>) return null;
  final parsed = OverallDiagnosis.fromJson(raw);
  if (parsed.coverage.trim().isEmpty ||
      !kOverallVerdicts.contains(parsed.verdict)) {
    notes.add('overall_coverage_missing');
    return null;
  }
  return parsed;
}

/// 检查 fullContent 尾部是否匹配 [YS_DIAGNOSIS] 的某个前缀
/// 返回匹配的前缀长度（0 = 不匹配，>0 = 可能正在到达）
/// 用于流式拦截，防止分隔符跨 chunk 到达时误转发
int getPendingMarkerPrefix(String fullContent) {
  const marker = kDiagnosisStart;
  // 从最长前缀开始检查（排除完整匹配）
  for (var len = marker.length - 1; len > 0; len--) {
    final prefix = marker.substring(0, len);
    if (fullContent.endsWith(prefix)) {
      return len;
    }
  }
  return 0;
}

/// 从自然语言展示文本中剥离 `[YS_DIAGNOSIS]` 协议块（T-20261208-03）。
///
/// 与 `stripFactBlock` 同口径：
/// - 无起始标记 → 原样返回；
/// - 有起始标记、缺结束标记（半截块）→ 起始标记及之后整段截断；
/// - 完整块 → 整段移除，前后自然语言拼接；
/// - 循环处理，兼容同一文本里出现多块。
///
/// 只用于展示/落库文本的兜底剥离；诊断 JSON 的解析落库仍走
/// [parseDiagnosis]，本函数不替代任何成败判定。
String stripDiagnosisBlock(String rawText) {
  if (rawText.isEmpty) return rawText;
  var text = rawText;
  while (true) {
    final start = text.indexOf(kDiagnosisStart);
    if (start == -1) return text;
    final end = text.indexOf(kDiagnosisEnd, start + kDiagnosisStart.length);
    final before = text.substring(0, start);
    if (end == -1) return before.trimRight();
    text = before + text.substring(end + kDiagnosisEnd.length);
  }
}

// ─── 诊断能力实现（选项 B 依赖倒置）────────────────────────────
//
// 委托到既有纯函数 parseDiagnosis / validateDiagnosisOutput /
// parseTrainingResult，自身无状态；UI 经 DiagnosisCapability 消费，
// 不直接依赖具体解析器。
//
// 三个方法名与顶层纯函数同名——方法体内同名标识符优先解析为实例成员，
// 故必须用私有别名委托到顶层函数，否则会无限自递归（Stack Overflow）。
// 见 2026-08-19 修复（GenUi 同款坑）。

/// 顶层实现别名：parseDiagnosis 委托
ParseResult _parseDiagnosisImpl(String rawText) => parseDiagnosis(rawText);

/// 顶层实现别名：validateDiagnosisOutput 委托
FullValidationResult _validateDiagnosisOutputImpl(
  String displayContent,
  Map<String, dynamic> rawJson, {
  AttitudeLevel? attitude,
}) => validateDiagnosisOutput(displayContent, rawJson, attitude: attitude);

/// 顶层实现别名：parseTrainingResult 委托
TrainingResult? _parseTrainingResultImpl(String content) =>
    parseTrainingResult(content);

class DiagnosisCapabilityImpl implements DiagnosisCapability {
  const DiagnosisCapabilityImpl();

  @override
  ParseResult parseDiagnosis(String rawText) => _parseDiagnosisImpl(rawText);

  @override
  FullValidationResult validateDiagnosisOutput(
    String displayContent,
    Map<String, dynamic> rawJson, {
    AttitudeLevel? attitude,
  }) =>
      _validateDiagnosisOutputImpl(displayContent, rawJson, attitude: attitude);

  @override
  TrainingResult? parseTrainingResult(String content) =>
      _parseTrainingResultImpl(content);
}
