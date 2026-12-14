// 诊断落库入参（原在 `diagnosis_repository.dart`，2026-12-11 拆出）。
//
// 为什么拆：仓库文件已 1024 行，R-019 文件级容差按 1%/批封顶 10 行；v52 给本轮
// 诊断加归因键（`fingerprint`）后必超容差，而「入参」本来就不该和 DAO 逻辑同居。
// `diagnosis_repository.dart` 里有 `export 'diagnosis_input.dart';`，既有 import
// 点一行不改。
import '../../services/diagnosis_fingerprint.dart';
import '../../types/teaching_types.dart';

/// 诊断落库入参（复刻 DiagnosisResult 类型）
/// 只包含 DAO 层需要的字段，AI 输出校验在 service 层做
class DiagnosisInput {
  final String sessionId;
  final String messageId;
  final List<Map<String, dynamic>> syndromes; // Syndrome[]
  final List<String> suggestedActions;
  final double confidence;
  final String? rootCauseAnalysis;
  final String? nextFocus;
  final String? feedbackSummary;
  final Map<String, dynamic>? teachingProgress;
  final String? targetRefType; // 'manuscript' | 'chapter' | null
  final String? targetRefId;
  final String? currentTeachingFocusId;
  final String? focusReason;
  final String? teachingMode; // S4: socratic/mirror/conflict/direct

  /// C126：是否教学轮（Teacher 二次流/反问学员）。true → 全量写 syndromes 且
  /// status='pending'（未确认结论，不参与诊断次数计数）；false（默认）→ 现行
  /// NO_OP 去重 + status='confirmed'。可选命名参数默认 false，不破坏既有构造点。
  final bool isTeachingRound;

  /// ★ ADR-0012（T-20261030-01 · v50）：轮次级排除记录（从未报出、判了否）。
  ///
  /// 轮次级（与 syndromes 同级），落 diagnosis_results.excluded_json（JSON 文本）。
  /// 可选，缺省 const []——无排除轮次与改造前完全一致（零行为变更）。
  /// ⚠️ B4 硬边界：绝不写入 active_problems / rejected 名册；UPSERT 循环
  /// 只遍历 [syndromes]，本字段是独立 List（.ai/adr/0012 §4）。
  final List<ParsedExclusion> excluded;

  /// v52：本轮诊断的归因键（可选；null ⇒ 六列全 NULL，归 `legacy` 组）。
  /// 拿不到 modelId / temperatureTier 就留 null，不写假值（纪律债 4）。
  final DiagnosisFingerprint? fingerprint;

  /// 本轮送诊的章正文（可选；T-20261214-09 E1）。
  ///
  /// **只在内存链上过**：不落库、不加 schema 列、不进 prompt。用途是让
  /// `commitDiagnosis` 作用域拿得到正文，供后续条目级回比（`-14-05`）、
  /// evidenceText 注入前置（G-17）、引文重锚（`-12-13-14`）消费。
  /// 装配侧 `SendMessageOptions.chapterFullText` 有值即透传；缺省 null，
  /// **不伪造空串**（`''` 与 null 必须可区分，见 [hasChapterText]）。
  final String? chapterText;

  DiagnosisInput({
    required this.sessionId,
    required this.messageId,
    required this.syndromes,
    required this.suggestedActions,
    required this.confidence,
    this.rootCauseAnalysis,
    this.nextFocus,
    this.feedbackSummary,
    this.teachingProgress,
    this.targetRefType,
    this.targetRefId,
    this.currentTeachingFocusId,
    this.focusReason,
    this.teachingMode,
    this.isTeachingRound = false,
    this.excluded = const [],
    this.fingerprint,
    this.chapterText,
  });

  /// 是否**真有**可用的章正文：null 与空串 / 纯空白都不算有正文。
  ///
  /// 下游核验（条目级回比 / 引文重锚）必须经本闸判断，不得把 `''` 当
  /// 「有正文」放行——空串会让逐字比对把全部引文判成 not_found。
  bool get hasChapterText =>
      chapterText != null && chapterText!.trim().isNotEmpty;
}
