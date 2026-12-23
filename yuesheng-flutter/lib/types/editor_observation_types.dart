// ─────────────────────────────────────────────────────────────
// Editor Observation DTO — 编辑观察结果类型（T-20261222-01 降层第 1 批）
//
// 2026-12-23：DTO 下沉到 `types/`；Schema 校验 / 硬限制函数仍在
// `lib/services/editor_validator.dart`。复刻 yuesheng-android
// src/services/editor-validator.ts。
// ─────────────────────────────────────────────────────────────

/// 单条编辑观察（schema 字段与 RN 侧一致）。
class EditorObservation {
  final String dimension;
  final String dimensionName;
  final String phenomenon;
  final List<String> evidence;
  final String readerImpact;
  final String observationVisibility;
  final String intentAlignment;

  const EditorObservation({
    required this.dimension,
    required this.dimensionName,
    required this.phenomenon,
    required this.evidence,
    required this.readerImpact,
    required this.observationVisibility,
    required this.intentAlignment,
  });
}

/// 一轮编辑观察结果。
class EditorResult {
  final String possibleIntent;
  final String intentConfidence;
  final List<EditorObservation> observations;
  final String overallImpression;
  final List<String> strengths;

  const EditorResult({
    required this.possibleIntent,
    required this.intentConfidence,
    required this.observations,
    required this.overallImpression,
    required this.strengths,
  });
}
