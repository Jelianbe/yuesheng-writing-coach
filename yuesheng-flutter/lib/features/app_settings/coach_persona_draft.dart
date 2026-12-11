// ─────────────────────────────────────────────────────────────
// coach_persona_draft — 自定义教练「表单值 → 草稿/预览人格」的纯组装层
//
// C1-3 第 2 批（动作层解耦）：本文件只做无副作用的纯函数——输入表单文本 /
// 结构化偏好取值，输出 [CoachPersona] 草稿或试听预览人格；不持有 BuildContext、
// 不读 ref、不碰仓储与 LLM 调用。仓储读写、revision 递增、弹框、提示等副作用
// 编排仍留在 coach_selector_card.dart 的 State 内。
//
// 与 coach_selector_views.dart / coach_persona_dialog_fields.dart 的分工：
// 视图文件只做 Widget 组装；本文件只做数据组装；动作 State 只编排副作用。
// ─────────────────────────────────────────────────────────────

import '../../config/shared_constants.dart';
import '../../services/persona_structured_constraints.dart';
import '../../types/coach_persona.dart';
import '../../types/teaching_types.dart';
import 'coach_persona_prompts.dart';

/// 把既有自定义教练的语气段合并成编辑器初始文本。
///
/// 旧数据的 `personaLayer` 自 2026-09-28 起不再单独收集，已并入语气框；
/// 这里把残留的 `systemPromptFragment` 与 `personaLayer` 按行拼接，
/// 与原编辑器初始化逻辑逐字节一致（空段跳过）。
String composeExistingPromptFragment(CoachPersona? existing) {
  final e = existing;
  final parts = <String>[
    if (e != null && e.systemPromptFragment.trim().isNotEmpty)
      e.systemPromptFragment.trim(),
    if (e != null && (e.personaLayer ?? '').trim().isNotEmpty)
      e.personaLayer!.trim(),
  ];
  return parts.join('\n');
}

/// 保存时由表单值组装草稿人格（不落库；写库由调用方编排）。
///
/// 入参均为调用方已 trim / 解析后的表单值；本函数只负责字段装配：
///  - 编辑态沿用既有 id，新建态用毫秒时间戳生成 id；
///  - 空列表简介回退「自定义教练」；
///  - 兼容壳占位 attitudeLevel=gentle 仅取色/取图标，语气以
///    systemPromptFragment 为准（见 CoachPersona.attitudeLevel 类注释）；
///  - 阈值 < 1 回退默认值；结构化偏好可空 = 不覆盖（注入层忽略）。
CoachPersona buildDraftPersona({
  required CoachPersona? existing,
  required String name,
  required String label,
  required String systemPromptFragment,
  required int threshold,
  String? expressionDensity,
  String? questionPreference,
  String? bufferWordPreference,
  bool? emojiAllowed,
}) {
  final e = existing;
  return CoachPersona(
    id: e?.id ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
    name: name,
    label: label.isEmpty ? '自定义教练' : label,
    isSystem: false,
    // 兼容壳占位（同预览）：草稿不落库，语气以 systemPromptFragment 为准。
    attitudeLevel: AttitudeLevel.gentle,
    systemPromptFragment: systemPromptFragment,
    // 人设层已并入语气段，不再单独写值；旧数据读侧仍兼容。
    personaLayer: null,
    iconKey: e?.iconKey,
    directExplainThreshold: threshold < 1
        ? kDefaultDirectExplainThreshold
        : threshold,
    expressionDensity: expressionDensity,
    questionPreference: questionPreference,
    bufferWordPreference: bufferWordPreference,
    emojiAllowed: emojiAllowed,
  );
}

/// 用当前表单值构造临时人格（仅供结构化约束组装 / 试听，不落库）。
///
/// 入参为已 trim 的表单文本；预览名留空回退「教练」，其余字段与草稿同口径。
CoachPersona buildPreviewPersona({
  required String name,
  required String systemPromptFragment,
  String? expressionDensity,
  String? questionPreference,
  String? bufferWordPreference,
  bool? emojiAllowed,
}) {
  return CoachPersona(
    id: '_preview',
    name: name.isEmpty ? '教练' : name,
    label: '',
    isSystem: false,
    // 兼容壳占位（同草稿）：预览不落库，语气以 systemPromptFragment 为准。
    attitudeLevel: AttitudeLevel.gentle,
    systemPromptFragment: systemPromptFragment,
    expressionDensity: expressionDensity,
    questionPreference: questionPreference,
    bufferWordPreference: bufferWordPreference,
    emojiAllowed: emojiAllowed,
  );
}

/// 读库教学方式原始值 → [TeachingMode]（非法 / 缺失回退疑问式）。
TeachingMode teachingModeFromRaw(String? raw) =>
    TeachingMode.fromString(raw) ?? TeachingMode.socratic;

/// 拼装润色用户消息（名字 + 当前语气想法，空者标「未填写」）。
String buildPolishUserMessage(String name, String tone) => [
  '教练名字：${name.isEmpty ? '（未填写）' : name}',
  '用户当前填写的语气想法：${tone.isEmpty ? '（未填写）' : tone}',
].join('\n');

/// 试听 system 提示词组装：试听 system 提示词 + 教练设定（语气 + 结构化约束）
/// + 全局红线；空语气 / 空约束段跳过，与原拼接顺序逐字节一致。
String buildAuditionSystemPrompt(String tone, String constraints) => [
  kCoachAuditionSystemPrompt,
  '教练设定：',
  if (tone.isNotEmpty) tone,
  if (constraints.isNotEmpty) constraints,
  kPersonaRedLine,
].join('\n');
