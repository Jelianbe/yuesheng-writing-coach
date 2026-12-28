// ─────────────────────────────────────────────────────────────
// 诊断输出生成校验 — 复刻 services/diagnosis-validator.ts
// 两层校验：
//   1. JSON schema 校验（字段白名单）
//   2. 自然语言校验（V-01/V-02/V-03/V-04）
// V-03（编号泄漏）真回填；V-04（sensei 糖水词）阻断；
// V-01/V-02（2026-12-28 起）均只记录不改写：命中句/段原样透传，仅记 fix 观测。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';
import '../config/shared_constants.dart';
import '../config/teaching_labels.dart' show kValidSeverities;
import '../types/teaching_types.dart';
import 'blocking_layer_gate.dart' show kBlockingLayers, normalizeBlockingLayer;
import 'package:writingcoach/contracts/diagnosis_capability.dart';
import 'decode_guard.dart';
import 'diagnosis_optional_field_reader.dart' show parseOptionalStringList;
import 'diagnosis_ghost_guard.dart';
import 'skill_registry.dart';
import 'syndrome_id_pattern.dart';
import '../types/syndrome_redirect.dart' show sanitizeRedirect;
import 'syndrome_registry.dart';
import 'technique_knowledge_base.dart';
import 'diagnosis_protocol_spec.dart';

export 'package:writingcoach/contracts/diagnosis_capability.dart';

/// 匹配所有 P0xx 格式的症候编号（P000-P099）
///
/// ⚠️ 模式由 [`kAnySyndromeIdRe`] 提供（`syndrome_id_pattern.dart`）——
/// **勿在此硬编码 `P0\d{2}`**：新开编号段时这里是「编号泄漏回填」的第一道
/// 防线，硬编码会让新段编号原样到达学员眼前（ADR-0003 甲-1 · S1 批）。
final RegExp kSyndromeCodeRe = kAnySyndromeIdRe;

/// 匹配所有 A0xx 格式的教学动作编号（A000-A099）
final RegExp kActionCodeRe = RegExp(r'A0\d{2}');

/// 匹配所有 T0xx 格式的**技法**编号（T000-T099）。
///
/// ADR-C105 A9：技法编号**确实会进 prompt**——`kTechniqueIndexContent`
/// （`technique_kb_content.dart:9`）的首列即裸编号，且 `_l2AltColumn`
/// （`technique_knowledge_base.dart:265`）对 P004/P005/P006/P007/P009
/// 直接输出 `T017/T018/T022`（**无技法名**）。该表经
/// `skill_registry.dart:214`（'technique-library-index'）→
/// `skill_layers.dart:96` 注入。此前 V-03 只覆盖 P0xx/A0xx ⇒ 模型回显裸
/// 技法编号时会**原样到达学员眼前**（prompt 自己声明「不暴露编号」）。
final RegExp kTechniqueCodeRe = RegExp(r'T0\d{2}');

const List<String> _kSugaryWords = [
  '加油',
  '真棒',
  '你可以的',
  '已经很好了',
  '没关系',
  '别灰心',
  '继续努力',
];

// ── R-009（C123 任务4）：V-01/V-02 判决守卫 ─────────────────────────────
// 背景：V-01/V-02 命中后只造 NlFix，而全 lib 无运行路径消费 .fixes/.valid
// （formatValidationErrors 无人调；flow_handler 只取 displayContent=cleaned）。
// 精度原则：只拦「确定性违规」，宁漏勿伤。
//  V-01：2026-12-28 回退为**只记录不改写**——命中段原样透传，仅记 V-01 fix 观测；
//        组合叙事特征 ≥3 项才判，不整段替换模型原话（见 diagnosis_ghost_guard.dart）。
//  V-02：2026-12-28 同口径**只记录不改写**——命中句原样透传，仅记 V-02 fix 观测；
//        判据：句首裸指令（你应该/你务必…）或 同句「全局量词+全局贬判」= 替下结论。

/// V-02b 全局量词：整篇/通篇/整体而言等「覆盖全篇」的措辞。
final RegExp _kGlobalQuantifier = RegExp(r'整篇|全文|通篇|全篇|整个(?:故事|章节|小说)?|整体而言');

/// V-02b 全局贬判词：须与 [_kGlobalQuantifier] 同句共现才拦（局部点评不算）。
/// 与 verdictDangerousWords 语义相近但不合并：后者对任一出现即拦（editor/teacher
/// hard-limit）；本表专司「全局定性」，且含 很差/不知所云/毫无逻辑 等前者没有的词。
final RegExp _kGlobalVerdict = RegExp(
  r'很差|太烂|平庸|失败|拖沓|空洞|毫无(?:亮点|逻辑|意义)|'
  r'完全(?:失败|不行|垮掉)|一无是处|不知所云|没救了',
);

/// 批次4（4.1 O6）：症候互斥对（原为知识库软约束，迁移到代码层防漂移）。
/// 与 syndrome_knowledge_base 手册中的互斥/前置/区分规则对齐：
///   - P004/P017：互斥校验（先排除对方）
///   - P013/P010：铺垫质量前置（无代价预期优先判 P010）
///   - P007/P015：触发信号差异化
const List<List<String>> _kMutexSyndromePairs = [
  ['P004', 'P017'],
  ['P013', 'P010'],
  ['P007', 'P015'],
];

/// W-21-B：互斥对表的**公开只读别名**（真源仍 = 上方 `_kMutexSyndromePairs`）。
/// 整合层 A2 结构性假设消费此表——只引用、不复制定义，防两处漂移。
const List<List<String>> kMutexSyndromePairs = _kMutexSyndromePairs;

/// confidence 缺失观测级 warning 码（只观测不拦截、缺省 0.0；坏值仍按 error 拒）。
const String kConfidenceMissingWarning = 'confidence_missing';

/// 批次4（4.1 O6）：症候互斥代码层校验——互斥对同时命中时返回 warning 提示。
/// warning 级起步（不阻断诊断落库），用于观察误伤率后再决定是否升级为拦截。
List<String> validateSyndromeMutexWarnings(List<String> syndromeIds) {
  final idSet = syndromeIds.toSet();
  final warnings = <String>[];
  for (final pair in _kMutexSyndromePairs) {
    if (idSet.contains(pair[0]) && idSet.contains(pair[1])) {
      warnings.add('症候互斥 ${pair[0]}/${pair[1]} 同时命中（互斥规则见知识库，warning 级仅记录）');
    }
  }
  return warnings;
}

/// T-20261024-05 批2：excluded 字段三项观测级校验（warning 级，循
/// [validateSyndromeMutexWarnings] 先例，不阻断落库、不影响 valid 判定）。
///
/// 对本轮 excluded 列表逐项观测：① ID 格式（锚定 P0xx，复用公开真源
/// [kAnchoredSyndromeIdRe]——非 parser 私有别名 `_kSyndromeIdRe`）；
/// ② ID 不在轮次候选集 C 内；③ ID 与本轮 syndromes 重复。
/// 候选集 C 为推导值（注册表现算），不入协议/模型/库，纯观测用。
List<String> validateExcludedWarnings(
  Map<String, dynamic> raw,
  List<String> parsedSyndromeIds,
) {
  final notes = <String>[];
  final excludedRaw = raw[kExcludedKey];
  if (excludedRaw is! List) return notes; // 缺失/非列表：无可观测项
  final syndromeIdSet = parsedSyndromeIds.toSet();
  final candidateSet = _buildExcludedCandidateSet(syndromeIdSet);
  for (final item in excludedRaw) {
    if (item is! Map) continue;
    final id = item[kSyndromeIdKey];
    if (id is! String) continue; // 非字符串：parser 侧已按空串缺失，这里不观测
    // ① ID 格式（复用公开真源锚定正则，非 parser 私有别名）
    if (!kAnchoredSyndromeIdRe.hasMatch(id)) {
      notes.add('excluded.id=$id 格式不符 P0xx 锚定（观测）');
    }
    // ③ 与 syndromes 重复
    if (syndromeIdSet.contains(id)) {
      notes.add('excluded.id=$id 已在本轮 syndromes 内（无需重复排除）');
      continue;
    }
    // ② 不在候选集 C
    if (!candidateSet.contains(id)) {
      notes.add('excluded.id=$id 不在本轮候选集内（观测）');
    }
  }
  return notes;
}

/// C1 只观测：零症候（syndromes 为空）却自报 `next_focus` 的共现（ADR-C63 同型）。
///
/// 依据：`09aeb4a2` 等 `syndromeCount: 0` 轮次仍带模型自报焦点（4 条中 1 条）。
/// 与 [validateExcludedWarnings] 同纪律——只返回 note 码，不改取值、不拦截落库；
/// 出口 = parser 的 `ParseResult.notes` → `diagnosisDropLog` → debugPrint。
List<String> validateNextFocusWarnings(
  List<Syndrome> syndromes,
  String? nextFocus,
) {
  if (syndromes.isNotEmpty || nextFocus == null) return const [];
  return const ['next_focus_without_syndromes'];
}

/// B1(c) · R-027（方案 i）：诊断 name 由注册表按 syndrome_id 精确回填。
///
/// - 未知 ID（syndromeNameOf=null）⇒ 保留模型原值，不猜名（见其 doc：
///   legacy 回退已删除，越界号应由 syndrome_id_format 观测暴露）；
/// - 一致 ⇒ 原值返回（等价替换，零行为变化）；
/// - 不一致 ⇒ 返回注册表值并追加 note（只记不用，不改行为/拦截）。
///
/// 纯函数、不改注册表与 ID。[notes] 可空：parser 链传 notes 记账，validator 链传 null 只回填。
///
/// 2026-12-25（回执 §二十六）：`name` 非 String / 空串也走同一兜底 —— 原来这里是
/// `as String` 硬 cast（非字符串抛 TypeError），只是被 parser 的整块拒掩盖了。有注册表名 ⇒
/// 用注册表名（空串计入 `syndrome_name_mismatch`，不另立码）；无 ⇒ 退回 `syndrome_id`。
String canonicalSyndromeName(Map<String, dynamic> s, List<String>? notes) {
  final id = s[kSyndromeIdKey] as String;
  final raw = s[kNameKey];
  final modelName = raw is String ? raw.trim() : '';
  final canonical = syndromeNameOf(id);
  if (canonical == null) return modelName.isEmpty ? id : modelName;
  if (modelName != canonical) notes?.add('syndrome_name_mismatch:$id');
  return canonical;
}

/// T-20261024-05 批2：轮次候选集 C（纯推导，不入协议/模型/库）。
///
/// C = ⋃（与 syndromes 命中症候 type 同组 且 techniques 交集非空的注册表症候）
///   ∪（与 syndromes 命中互斥对的注册表症候）。
Set<String> _buildExcludedCandidateSet(Set<String> syndromeIdSet) {
  final c = <String>{};
  for (final rec in kSyndromeRegistry) {
    if (!syndromeIdSet.contains(rec.id)) continue;
    final recTech = rec.techniques.toSet();
    for (final other in kSyndromeRegistry) {
      if (other.type == rec.type &&
          other.techniques.toSet().intersection(recTech).isNotEmpty) {
        c.add(other.id);
      }
    }
    for (final pair in _kMutexSyndromePairs) {
      if (pair[0] == rec.id) c.add(pair[1]);
      if (pair[1] == rec.id) c.add(pair[0]);
    }
  }
  return c;
}

/// 真拦截类型集合：V-03 + V-04
const Set<String> _kBlockingFixTypes = {'V-03', 'V-04'};

/// 校验错误 / JSON schema 校验结果 / 自然语言修复项 / 自然语言校验结果 /
/// 完整校验结果 等 DTO 已上移至 contracts/diagnosis_capability.dart，
/// 本文件经 import 复用，不再重复定义。

/// syndromes 字段整体校验（必须是数组 + 逐项，R-019 拆出）。
/// 允许空数组：零症候诊断（clean / insufficient 档）合法，下游由 diagnosis_card
/// 渲染「本次未发现显著问题」兜底（D04 / ADR-C102）。
void _validateSyndromesField(
  dynamic syndromes,
  List<ValidationError> errors,
  List<String> parsedSyndromeIds,
) {
  if (syndromes is! List) {
    errors.add(
      const ValidationError(field: kSyndromesKey, message: 'syndromes 必须为数组'),
    );
    return;
  }
  for (var i = 0; i < syndromes.length; i++) {
    _validateSyndromeEntry(syndromes[i], i, errors, parsedSyndromeIds);
  }
}

/// 单项 syndrome 校验（R-019 拆出）。
void _validateSyndromeEntry(
  dynamic s,
  int i,
  List<ValidationError> errors,
  List<String> parsedSyndromeIds,
) {
  if (s is! Map<String, dynamic>) {
    errors.add(ValidationError(field: 'syndromes[$i]', message: '必须为对象'));
    return;
  }
  if (s[kSyndromeIdKey] is! String || (s[kSyndromeIdKey] as String).isEmpty) {
    errors.add(
      ValidationError(field: 'syndromes[$i].syndrome_id', message: '必须为非空字符串'),
    );
  } else {
    parsedSyndromeIds.add(s[kSyndromeIdKey] as String);
  }
  // ★ `name` 不做整块拒（2026-12-26，回执 §二十八）：errors 非空 ⇒ valid=false ⇒
  // `validateDiagnosisOutput` 返回 diagnosis=null ⇒ rejectReason=null ⇒
  // `classifyParseOutcome` 归不了类 ⇒ 失败卡 reason=**unknown**（真机 6 次复现
  // 「诊断没能完成（unknown）」+ 无 CommitChain + 无 V3 信号）。上一轮「报错不会丢
  // 诊断卡」是误判。现与 parser 同口径：`canonicalSyndromeName` 按 id 回填真名，
  // 观测走 parser 的 `syndrome_name_not_string` note。
  // 其余四字段（severity/evidence/explanation/suggested_actions）保留整块拒：与
  // parser 同名拒因是**两侧同口径**既有契约（`diagnosis_lock_contract_test` 组6 锁着）。
  final sev = s[kSeverityKey];
  if (sev is! String || !kValidSeverities.contains(sev)) {
    errors.add(
      ValidationError(field: 'syndromes[$i].severity', message: '必须为 L1/L2/L3'),
    );
  }
  if (s[kEvidenceKey] is! List) {
    errors.add(
      ValidationError(field: 'syndromes[$i].evidence', message: '必须为数组'),
    );
  }
  if (s[kExplanationKey] is! String) {
    errors.add(
      ValidationError(field: 'syndromes[$i].explanation', message: '必须为字符串'),
    );
  }
}

/// JSON schema 校验
DiagnosisValidationResult validateDiagnosisSchema(dynamic raw) {
  if (raw is! Map<String, dynamic>) {
    return const DiagnosisValidationResult(
      valid: false,
      errors: [ValidationError(field: '', message: '根对象必须是 JSON 对象')],
    );
  }

  final errors = <ValidationError>[];
  final parsedSyndromeIds = <String>[];

  // syndromes: 数组（允许为空，零症候合法；逐项校验拆至 _validateSyndromesField）
  _validateSyndromesField(raw[kSyndromesKey], errors, parsedSyndromeIds);

  // suggested_actions: string[]
  if (raw[kSuggestedActionsKey] is! List ||
      (raw[kSuggestedActionsKey] as List).any((a) => a is! String)) {
    errors.add(
      const ValidationError(field: kSuggestedActionsKey, message: '必须为字符串数组'),
    );
  }

  final conf = raw[kConfidenceKey];
  final confidenceMissing = conf == null;
  if (!confidenceMissing && (conf is! num || conf < 0 || conf > 1)) {
    errors.add(
      const ValidationError(field: kConfidenceKey, message: '必须为 0-1 之间的数字'),
    );
  }

  if (errors.isNotEmpty) {
    return DiagnosisValidationResult(valid: false, errors: errors);
  }
  // 批次4（4.1 O6）：互斥症候 warning 级提示（不阻断，观察误伤率）
  final mutexWarnings = validateSyndromeMutexWarnings(parsedSyndromeIds);
  // T-20261024-05 批2：excluded 三项观测级 note（同 warning 通道，不影响
  // valid/error 判定——与互斥 warning 同型，只观测不拦截）。
  final excludedWarnings = validateExcludedWarnings(raw, parsedSyndromeIds);
  final confidenceWarnings = confidenceMissing
      ? [kConfidenceMissingWarning]
      : const <String>[];
  return DiagnosisValidationResult(
    valid: true,
    errors: const [],
    warnings: [...mutexWarnings, ...excludedWarnings, ...confidenceWarnings],
    data: raw,
  );
}

/// 自然语言校验
NlValidationResult validateNaturalLanguage(
  String raw, {
  AttitudeLevel? attitude,
}) {
  final fixes = <NlFix>[];
  final codeResult = _applyCodeReplacement(raw);
  var cleaned = codeResult.text;
  if (codeResult.codes.isNotEmpty) {
    fixes.add(
      NlFix(
        type: 'V-03',
        original: codeResult.codes.join(', '),
        replacement: '已回填症候/动作名',
      ),
    );
  }
  // V-01 R-009：代写段只记录不改写（text 原样透传，命中记 V-01 fix）
  final v01 = detectGhostWriteSegments(cleaned);
  cleaned = v01.text;
  fixes.addAll(v01.fixes);
  fixes.addAll(_detectSugaryWords(cleaned, attitude));
  // V-02 R-009：判决句整句降级（句首裸指令 / 全局定性）
  final v02 = _applyVerdictSentenceGuard(cleaned);
  cleaned = v02.text;
  fixes.addAll(v02.fixes);
  return NlValidationResult(
    valid: !fixes.any((f) => _kBlockingFixTypes.contains(f.type)),
    fixes: fixes,
    cleaned: cleaned,
  );
}

/// V-03 编号泄漏回填（R-019 拆出：validateNaturalLanguage）。
///
/// P0'-3（2026-09-30）：原实现把编号抹成 `【症候】/【动作】` 空壳，而**全仓没有
/// 反向渲染器**（`【症候】` 的出现点只有本文件这一处产生它）⇒ 用户直接读到占位符
/// （2026-09-30 取证实测 68 处，见 docs/audits/2026-09-30-0.3.5诊断质量取证.md §6）。
/// 改为**回填名称**：
///   `P007` → `「角色空心化」`（精确匹配优先；LLM 偶发旧编号经 mergeMap 归一）
///   `A001` → `「缩小范围」`
///   `T017` → `「悬念伏笔法」`（ADR-C105 A9 新增第三族）
/// 查不到名的编号（越界/拼错，如 P099）仍退化为占位符——"编号不外泄"这条底线不破。
({String text, List<String> codes}) _applyCodeReplacement(String cleaned) {
  final codes = <String>[];
  var out = cleaned.replaceAllMapped(kSyndromeCodeRe, (match) {
    final code = match.group(0)!;
    codes.add(code);
    final name = syndromeNameOf(code);
    return name == null ? '【症候】' : '「$name」';
  });
  out = out.replaceAllMapped(kActionCodeRe, (match) {
    final code = match.group(0)!;
    codes.add(code);
    final name = actionNameOf(code);
    return name == null ? '【动作】' : '「$name」';
  });
  // ADR-C105 A9：技法编号同款回填（`T017` → 「悬念伏笔法」）。
  // 查不到名（越界/拼错，如 T099）仍退化为占位符——「编号不外泄」底线不破。
  out = out.replaceAllMapped(kTechniqueCodeRe, (match) {
    final code = match.group(0)!;
    codes.add(code);
    final name = techniqueNameOf(code);
    return name == null ? '【技法】' : '「$name」';
  });
  return (text: out, codes: codes);
}

/// V-04 sensei 档禁止糖水词（真拦截，R-019 拆出）。
List<NlFix> _detectSugaryWords(String cleaned, AttitudeLevel? attitude) {
  final fixes = <NlFix>[];
  if (attitude != AttitudeLevel.sensei) return fixes;
  for (final word in _kSugaryWords) {
    if (cleaned.contains(word)) {
      fixes.add(
        NlFix(type: 'V-04', original: word, replacement: '（sensei 档禁止糖水词，已拦截）'),
      );
    }
  }
  return fixes;
}

/// V-02 R-009 判决句守卫（只记录、不改写）。
///
/// 【口径变更 2026-12-28 晚】与 V-01 同口径：守卫**不改写 assistant 原话**，
/// 返回 text 与入参逐字相等；命中只记 NlFix(type:'V-02') 供观测，用户可见文本
/// 不再出现固定降级话术。R-009「不贴标签」是标签政策，不等于必须塞一句固定文案。
///
/// 逐句判两类（命中即记一条，宁漏勿伤）：
///   - V-02a 句首裸指令：trim 后以 diagnosisVerdictPhrases 之一开头
///     （引号包裹的教学例句句首是引号，天然豁免）；
///   - V-02b 全局定性：同句内 [_kGlobalQuantifier] 与 [_kGlobalVerdict] 共现。
({String text, List<NlFix> fixes}) _applyVerdictSentenceGuard(String cleaned) {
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

/// 完整校验（JSON schema + 自然语言）
FullValidationResult validateDiagnosisOutput(
  String displayContent,
  dynamic diagnosisJson, {
  AttitudeLevel? attitude,
}) {
  final jsonValidation = validateDiagnosisSchema(diagnosisJson);
  final nlValidation = validateNaturalLanguage(
    displayContent,
    attitude: attitude,
  );

  final passed = jsonValidation.valid && nlValidation.valid;

  ParsedDiagnosis? diagnosis;
  // ADR-C64：漂移 warning 合并进既有 jsonValidation.warnings。
  // 不动 valid —— 判错会丢弃整块诊断，与 N5 裁决冲突（见
  // _collectOptionalFieldDrifts 注释）。无漂移时 jsonResult 与
  // jsonValidation 完全等价，既有行为逐字节不变。
  var jsonResult = jsonValidation;
  if (jsonValidation.valid && jsonValidation.data != null) {
    final data = jsonValidation.data!;
    final drifts = _collectOptionalFieldDrifts(data);
    diagnosis = _mapToParsedDiagnosis(data);
    if (drifts.isNotEmpty) {
      jsonResult = DiagnosisValidationResult(
        valid: jsonValidation.valid,
        errors: jsonValidation.errors,
        warnings: [...jsonValidation.warnings, ...drifts],
        data: jsonValidation.data,
      );
    }
  }

  return FullValidationResult(
    passed: passed,
    displayContent: nlValidation.cleaned,
    diagnosis: diagnosis,
    jsonValidation: jsonResult,
    nlValidation: nlValidation,
  );
}

/// 将通过 schema 校验的 Map 映射为 ParsedDiagnosis
ParsedDiagnosis _mapToParsedDiagnosis(Map<String, dynamic> data) {
  final syndromes = _parseSyndromes(data);

  final suggestedActions = (data[kSuggestedActionsKey] as List).cast<String>();

  final teaching = _resolveTeachingPlan(data);

  // ADR-C64：可选字段 schema 不校验类型、原硬 cast 改安全读取（非 String 按缺失）；
  // 漂移由 _collectOptionalFieldDrifts 产 warning。详 _readOptionalRawFields doc。
  final raw = _readOptionalRawFields(data, teaching.plan);

  // N3-a（ADR-C65）：与 parser 侧同款校验——prompt 三处明写「必须从本轮
  // syndromes 中选取」。两条解析路径必须一致，否则重演 N8（parser 白名单 /
  // validator 不校验）的老问题。越界置 null → 走 focus-resolver fallback，
  // 这是 prompt 自己声明的既有行为，不是新造路径。
  final focusId = _resolveFocusId(syndromes, raw.focusIdRaw);
  // AC-1：confidence 已降级为可选，缺失按 0.0（坏值已在 schema 处拒）；不得裸 cast。
  final conf = data[kConfidenceKey];
  return ParsedDiagnosis(
    syndromes: syndromes,
    suggestedActions: suggestedActions,
    confidence: conf is num ? conf.toDouble() : 0.0,
    rootCauseAnalysis: raw.rootCauseRaw is String ? raw.rootCauseRaw : null,
    // 漂移时回退到 teachingPlan.next_step——与 next_focus 缺失时行为一致
    nextFocus: raw.nextFocusRaw is String
        ? raw.nextFocusRaw
        : teaching.nextStep,
    feedbackSummary: raw.feedbackRaw is String ? raw.feedbackRaw : null,
    suggestedPhase: TeachingPhase.fromString(
      raw.phaseRaw is String ? raw.phaseRaw : null,
    ),
    suggestedBeginnerLevel: BeginnerLevel.fromString(
      raw.levelRaw is String ? raw.levelRaw : null,
    ),
    teachingMode: TeachingMode.fromString(
      raw.modeRaw is String ? raw.modeRaw : null,
    ),
    currentTeachingFocusId: focusId,
    focusReason: raw.focusReasonRaw is String ? raw.focusReasonRaw : null,
    styleProfile: _parseStyleProfile(data),
    overall: _parseOverall(data),
    // T-20261024-05 批2：轮次级排除列表安全读（生产链由本装配覆盖 parser 结果，
    // 故 excluded 必须在此同型读取；无键 ⇒ const []，零行为变更）。详 _parseExcluded doc。
    excluded: _parseExcluded(data),
    blockingLayer: normalizeBlockingLayer(data[kBlockingLayerKey]),
    // T-20261219-21：可选 string[]（本章练习项），口径与 parser 侧共用唯一定义源。
    currentGoals: parseOptionalStringList(data, kCurrentGoalsKey),
  );
}

/// 可选字段安全读取（ADR-C64：schema 不校验类型，非 String 按缺失处理）。
/// 由 _collectOptionalFieldDrifts 产出 warning（R-019 拆出）。
///
/// 2026-09-17：字段类型由 `dynamic` 收紧为 `String?`。本函数已是「非 String
/// 一律按缺失」的唯一收敛点，就地收敛后上游 `_mapToParsedDiagnosis` 里 7 处
/// `is String ? x : null` 的类型在编译期即可证明（严格模式下原报 7 条
/// argument_type_not_assignable）。收敛逻辑与原逐处判断完全等价 ⇒ 零行为变更。
/// 注：漂移检测走 _collectOptionalFieldDrifts(data) 读**原始** Map，不经本函数，
/// 故收敛不影响漂移告警。
({
  String? nextFocusRaw,
  String? rootCauseRaw,
  String? feedbackRaw,
  String? phaseRaw,
  String? levelRaw,
  String? modeRaw,
  String? focusIdRaw,
  String? focusReasonRaw,
})
_readOptionalRawFields(
  Map<String, dynamic> data,
  Map<String, dynamic>? teachingPlan,
) {
  String? asText(Object? v) => v is String ? v : null;
  return (
    nextFocusRaw: asText(data[kNextFocusKey]),
    rootCauseRaw: asText(data[kRootCauseAnalysisKey]),
    feedbackRaw: asText(data[kFeedbackSummaryKey]),
    phaseRaw: asText(data[kSuggestedPhaseKey]),
    levelRaw: asText(data['suggested_beginner_level']),
    modeRaw: asText(data['teaching_mode']),
    focusIdRaw: asText(teachingPlan?[kCurrentTeachingFocusIdKey]),
    focusReasonRaw: asText(teachingPlan?[kFocusReasonKey]),
  );
}

/// N3-a（ADR-C65）：focus 必须从本轮 syndromes 中选取（R-019 拆出）。
String? _resolveFocusId(List<Syndrome> syndromes, dynamic focusIdRaw) {
  final syndromeIds = syndromes.map((s) => s.syndromeId).toSet();
  return focusIdRaw is String && syndromeIds.contains(focusIdRaw)
      ? focusIdRaw
      : null;
}

/// teaching_plan 安全解析（R-019 拆出：_mapToParsedDiagnosis）。
({Map<String, dynamic>? plan, String? nextStep}) _resolveTeachingPlan(
  Map<String, dynamic> data,
) {
  final plan = data[kTeachingPlanKey] is Map<String, dynamic>
      ? data[kTeachingPlanKey] as Map<String, dynamic>
      : null;
  return (plan: plan, nextStep: _resolveNextStep(plan));
}

/// syndromes 列表解析（R-019 拆出：_mapToParsedDiagnosis）。
List<Syndrome> _parseSyndromes(Map<String, dynamic> data) {
  final syndromesRaw = data[kSyndromesKey] as List;
  return syndromesRaw.map((s) {
    final m = s as Map<String, dynamic>;
    final rawEvidence = m[kEvidenceKey];
    // T-20261220-09 裁定 C：与 parser 同判据——evidence 逐条丢弃非 String
    // 元素（不留 `toString()` 改形证据）；漂移由 _collectSyndromeDrifts 留痕。
    return Syndrome.fromJson({
      ...m,
      if (rawEvidence is List)
        kEvidenceKey: rawEvidence.whereType<String>().toList(),
      kNameKey: canonicalSyndromeName(m, null),
    });
  }).toList();
}

/// T-20261024-05 批2：excluded 轮次级列表安全读（与 parser 链同型三件套：
/// null/非 List 按缺失 ⇒ const []；类型守卫；空串按缺失）。
///
/// T-20261220-09 裁定 A：改走 [ParsedExclusion.fromJson]（内含 `sanitizeRedirect`
/// 净化）——撤销改道三字段在 validator 装配路径同样保留，失配丢字段不丢记录；
/// 失配留痕由 `_collectExcludedRedirectDrifts` 写进 warning 面（分块侧先例见
/// progressive_diagnosis.dart）。
List<ParsedExclusion> _parseExcluded(Map<String, dynamic> data) {
  final raw = data[kExcludedKey];
  if (raw is! List) return const <ParsedExclusion>[];
  return raw
      .whereType<Map<String, dynamic>>()
      .map((e) => ParsedExclusion.fromJson(e))
      .toList();
}

/// teaching_plan.next_step 安全读取（R-019 拆出：_mapToParsedDiagnosis）。
String? _resolveNextStep(Map<String, dynamic>? teachingPlan) {
  if (teachingPlan == null || teachingPlan[kNextStepKey] is! String) {
    return null;
  }
  return teachingPlan[kNextStepKey] as String;
}

/// 可选字段类型漂移检测（ADR-C64）
///
/// `validateDiagnosisSchema` 只校验必填三项，可选字段的类型完全不校验。
/// 这些字段在 `_mapToParsedDiagnosis` 中原为硬 cast，类型漂移会抛 TypeError，
/// 连带丢掉已算好的 NL 清洗结果（V-03 失效，见 ADR-C64 §1.2 实测）。
/// 改安全读取后崩溃消失，但漂移本身不能无声消失。
///
/// **为什么不判为 error**：判错会让 `jsonValidation.valid` 变 false，
/// `validateDiagnosisOutput:267` 的条件不成立 → `diagnosis = null`，
/// 整块诊断被丢弃，放大「输出了但不落库」，与 N5「只观测不拦截」的裁决
/// 同向恶化。故只产出 warning，由调用方决定是否上报。
///
/// 字段清单与 `_mapToParsedDiagnosis` 的安全读取**必须同步修改**——
/// 新增可选字段时两边都要加，否则会出现「静默丢弃且不留痕」。
List<String> _collectOptionalFieldDrifts(Map<String, dynamic> data) {
  final drifts = <String>[];

  void check(String field) {
    final v = data[field];
    if (v != null && v is! String) {
      drifts.add('可选字段 $field 类型漂移（${v.runtimeType}），已按缺失处理');
    }
  }

  check(kNextFocusKey);
  check(kRootCauseAnalysisKey);
  check(kFeedbackSummaryKey);
  check(kSuggestedPhaseKey);
  check('suggested_beginner_level');
  check('teaching_mode');
  check(kBlockingLayerKey);
  final blRaw = data[kBlockingLayerKey];
  if (blRaw is String && !kBlockingLayers.contains(blRaw)) {
    drifts.add('可选字段 blocking_layer 取值漂移（$blRaw），已按 none 处理');
  }

  final syndromeIdSet = _collectSyndromeDrifts(data, drifts);
  _collectTeachingPlanDrifts(data, drifts, syndromeIdSet);
  _collectExcludedRedirectDrifts(data, drifts);

  return drifts;
}

/// syndromes[].reader_impact 类型漂移 + syndrome_id 收集（R-019 拆出）。
/// 返回本轮 syndromes 的 id 集合，供 N3-a 越界校验使用。
Set<String> _collectSyndromeDrifts(
  Map<String, dynamic> data,
  List<String> drifts,
) {
  final syndromeIdSet = <String>{};
  final syndromesRaw = data[kSyndromesKey];
  if (syndromesRaw is! List) return syndromeIdSet;
  for (var i = 0; i < syndromesRaw.length; i++) {
    if (syndromesRaw[i] is! Map<String, dynamic>) continue;
    final syndrome = syndromesRaw[i] as Map<String, dynamic>;
    final sid = syndrome[kSyndromeIdKey];
    if (sid is String) syndromeIdSet.add(sid);
    final ri = syndrome[kReaderImpactKey];
    if (ri != null && ri is! String) {
      drifts.add(
        '可选字段 syndromes[$i].reader_impact 类型漂移'
        '（${ri.runtimeType}），已按缺失处理',
      );
    }
    // ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态两要素的类型漂移留痕。
    //   解析侧按缺失处理（归一化为 null）⇒ 该条无形态证据 ⇒ 资格闸按 v1 行为。
    //   ⚠️ 「按缺失处理」若不留痕就成了静默丢弃（与 N3-a 同款纪律）。
    final ffc = syndrome[kFormFactCountKey];
    if (ffc != null && normalizeFormFactCount(ffc) == null) {
      drifts.add(
        '可选字段 syndromes[$i].form_fact_count 类型漂移'
        '（${ffc.runtimeType}），已按缺失处理',
      );
    }
    final fs = syndrome[kFormStructureKey];
    if (fs != null && normalizeFormStructure(fs) == null) {
      drifts.add(
        '可选字段 syndromes[$i].form_structure 类型漂移'
        '（${fs.runtimeType}），已按缺失处理',
      );
    }
    _collectSyndromeValueDrifts(i, syndrome, drifts);
  }
  return syndromeIdSet;
}

/// T-20261220-09 裁定统一：`evidence` 元素 / `intervention_value` /
/// `pending_context` 三处漂移留痕（R-019 拆出，只观测不判错、不动 valid）。
///
/// 与 parser 侧宽容口径同源：`evidence` 非 String 元素逐条丢弃（与 parser 的
/// `syndrome_evidence_element_dropped` 一一对应）；`intervention_value` 越界/
/// 非字符串、`pending_context` 非 bool 均按缺失处理（归一化为 null）。
void _collectSyndromeValueDrifts(
  int i,
  Map<String, dynamic> syndrome,
  List<String> drifts,
) {
  final evidence = syndrome[kEvidenceKey];
  if (evidence is List) {
    for (var j = 0; j < evidence.length; j++) {
      final el = evidence[j];
      if (el is! String) {
        drifts.add(
          '可选字段 syndromes[$i].evidence[$j] 元素类型漂移'
          '（${el.runtimeType}），已丢弃该元素',
        );
      }
    }
  }
  final iv = syndrome[kInterventionValueKey];
  if (iv != null && normalizeInterventionValue(iv) == null) {
    drifts.add('可选字段 syndromes[$i].intervention_value 取值漂移（$iv），已按缺失处理');
  }
  final pc = syndrome['pending_context'];
  if (pc != null && normalizePendingContext(pc) == null) {
    drifts.add(
      '可选字段 syndromes[$i].pending_context 类型漂移'
      '（${pc.runtimeType}），已按缺失处理',
    );
  }
}

/// T-20261220-09 裁定 A：excluded[].redirect 失配留痕（与装配同源净化）。
///
/// 装配走 `ParsedExclusion.fromJson` → `sanitizeRedirect`：失配即丢该字段、
/// 不丢整条排除记录。分块侧把 traces 写进 note description
/// （progressive_diagnosis.dart 先例），合并链无 description 可写 ⇒ 记 warning。
void _collectExcludedRedirectDrifts(
  Map<String, dynamic> data,
  List<String> drifts,
) {
  final excludedRaw = data[kExcludedKey];
  if (excludedRaw is! List) return;
  for (var i = 0; i < excludedRaw.length; i++) {
    final e = excludedRaw[i];
    if (e is! Map<String, dynamic> || e['redirect'] == null) continue;
    final sid = e[kSyndromeIdKey] is String ? e[kSyndromeIdKey] as String : '';
    final f = sanitizeRedirect(e['redirect'], ownerSyndromeId: sid);
    for (final t in f.traces) {
      drifts.add('excluded[$i].redirect 失配留痕：$t');
    }
  }
}

/// teaching_plan 字段漂移 + N3-a 越界校验（R-019 拆出）。
void _collectTeachingPlanDrifts(
  Map<String, dynamic> data,
  List<String> drifts,
  Set<String> syndromeIdSet,
) {
  final teachingPlan = data[kTeachingPlanKey];
  if (teachingPlan is! Map<String, dynamic>) return;

  void checkPlan(String field) {
    final v = teachingPlan[field];
    if (v != null && v is! String) {
      drifts.add(
        '可选字段 teaching_plan.$field 类型漂移'
        '（${v.runtimeType}），已按缺失处理',
      );
    }
  }

  checkPlan(kCurrentTeachingFocusIdKey);
  checkPlan(kFocusReasonKey);

  // N3-a（ADR-C65）：类型合法但**越界**（不在本轮 syndromes 中）是另一类
  // 违规——checkPlan 只管类型，管不了成员关系。越界值会被置 null 走向
  // focus-resolver fallback，必须留痕，否则又是「静默丢弃且不留痕」。
  final ctf = teachingPlan[kCurrentTeachingFocusIdKey];
  if (ctf is String && !syndromeIdSet.contains(ctf)) {
    drifts.add(
      'teaching_plan.current_teaching_focus_id = $ctf 不在本轮 syndromes 中，'
      '已按缺失处理（走 fallback 优先级表）',
    );
  }
}

/// 解析可选 style_profile（批次53；缺失/非法返回 null，不阻断诊断）
WritingStyleProfile? _parseStyleProfile(Map<String, dynamic> data) {
  final raw = data['style_profile'];
  if (raw is! Map<String, dynamic>) return null;
  try {
    return WritingStyleProfile.fromJson(raw);
  } catch (e, st) {
    logDecodeFailure(field: 'diagnosis', error: e, stack: st, category: 'api');
    return null; // 缺 summary 等非法结构 → 忽略
  }
}

/// 解析整体判定（ADR-0006；与 parser 侧 `_parseOverall` 同规则）。
/// H-3：coverage 缺失/空串或 verdict 非三档 ⇒ 置 null（不阻断其余字段）。
OverallDiagnosis? _parseOverall(Map<String, dynamic> data) {
  final raw = data[kOverallKey];
  if (raw is! Map<String, dynamic>) return null;
  final parsed = OverallDiagnosis.fromJson(raw);
  if (parsed.coverage.trim().isEmpty) return null;
  if (!kOverallVerdicts.contains(parsed.verdict)) return null;
  return parsed;
}

/// 格式化校验错误信息
String formatValidationErrors(FullValidationResult result) {
  final parts = <String>[];
  if (!result.jsonValidation.valid) {
    parts.add('[JSON 校验] ${result.jsonValidation.errors.length} 个错误:');
    for (final e in result.jsonValidation.errors) {
      parts.add('  - ${e.field}: ${e.message}');
    }
  }
  if (!result.nlValidation.valid) {
    for (final fix in result.nlValidation.fixes) {
      if (fix.type == 'V-03') {
        parts.add('[V-03 编号泄漏] 已替换: ${fix.original} → ${fix.replacement}');
      }
    }
  }
  return parts.join('\n');
}
