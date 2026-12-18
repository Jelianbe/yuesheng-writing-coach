// SkillLoadContextBuilder — SkillLoadContext 数据装配顶层函数
// （T-20261215-04 批 4 小拆，自 `prompt_assembly_service.dart` 逐字搬出）
//
// 搬出内容：原宿主私有 `_buildSkillLoadContext`（R-019 拆出 · ADR-0022 乙轻形态）。
// 为什么独立文件：它只做「入参 + SendMessageOptions + 禁用症候集现取回调 →
// SkillLoadContext」的纯数据装配，文件内唯一实例状态依赖是读回调 —— 改为显式
// 入参后即可脱离宿主（真分解 = 独立库 + 显式依赖）。
//
// 依赖方向：只 import contracts/teaching_capability.dart（SkillLoadContext）、
// chat_message_types.dart（SendMessageOptions）、services/proficiency_parser.dart
// （matchProficiencyNameOrNull；边界复位批自 features/onboarding 下沉）、
// types/coach_persona.dart（CoachPersona）、types/teaching_types.dart
// （TeachingPhase / AttitudeLevel / TeachingSubphase）；
// **不 import `prompt_assembly_service.dart`** ⇒ 无环。
//
// ⚠️ disabledSyndromeIds 必须**现取**：在函数体内调用 readDisabledSyndromeIds()，
// 不提前求值、不缓存（t20261214_10 C5 钉住「第二次调用反映新集合且 identical
// false」）。
//
// 等价值矩阵：test/services/t20261214_10_load_context_equivalence_test.dart
// （10 例 C1–C9）+ test/services/t20261215_02_load_context_wiring_test.dart（三信号）。
import 'package:writingcoach/contracts/teaching_capability.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/proficiency_parser.dart'
    show matchProficiencyNameOrNull;
import 'package:writingcoach/types/coach_persona.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 构造装载上下文（R-019 拆出 · ADR-0022 乙轻形态）：从消息选项与相位装配
/// `SkillLoadContext`，单一构造点。三个本轮信号字段（`hasChapterText` /
/// `selfReportedLevel` / `hasPriorDiagnosis`）已接入管道（2026-12-15 接线批），
/// 本步只做取数与透传、不做判定：阈值未用、判定表未开（第二步另批）。
///
/// 形态说明：ADR-0022 写的是 `static`，但 `disabledSyndromeIds` 须现取（该集合
/// 可变），纯静态上下文里没有实例状态可读；本函数以 [readDisabledSyndromeIds]
/// 显式回调入参实现同一件事 —— 读点位置与调用时机与搬出前一致（构造
/// `SkillLoadContext` 时调用一次）。
SkillLoadContext buildSkillLoadContext({
  required TeachingPhase phase,
  required AttitudeLevel attitude,
  required TeachingSubphase? subphase,
  required bool isBeginner,
  required bool isOutlineContext,
  required SendMessageOptions options,
  required CoachPersona? activePersona,
  required bool forceSceneFirst,
  String? content,
  bool? hasPriorDiagnosis,
  required Set<String> Function() readDisabledSyndromeIds,
}) {
  return SkillLoadContext(
    phase: phase,
    attitude: attitude,
    teachingMode: options.teachingMode,
    subphase: subphase,
    isBeginner: isBeginner,
    isOutlineContext: isOutlineContext,
    disabledSyndromeIds: readDisabledSyndromeIds(),
    activePersona: activePersona,
    forceDiagnosisSceneFirst: forceSceneFirst,
    // W-45 窄改①：真实位次透传（两者皆 null ⇒ 位置块逐字节不变）。
    chapterOrder: options.chapterOrder,
    totalChapters: options.totalChapters,
    // 本轮信号：正文须同时满足「≥200 字 ∧ ≥2 个非空段」（舰长批 T-20261214-02）。
    hasChapterText:
        options.chapterFullText != null &&
        _meetsChapterThreshold(options.chapterFullText!),
    selfReportedLevel: content == null
        ? null
        : matchProficiencyNameOrNull(content),
    hasPriorDiagnosis: hasPriorDiagnosis,
  );
}

/// 正文阈值：trim 后 ≥200 字且非空行 ≥2（L=200 / P=2，初值经舰长批）。
bool _meetsChapterThreshold(String text) {
  final trimmed = text.trim();
  if (trimmed.length < 200) return false;
  final paragraphs = trimmed
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .length;
  return paragraphs >= 2;
}
