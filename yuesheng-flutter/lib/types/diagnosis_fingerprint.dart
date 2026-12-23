// ─────────────────────────────────────────────────────────────
// 诊断归因键 DTO（T-20261222-01 降层第4批 · 自 services 下沉 types）
//
// 零依赖：仅 String / String? 字段 + key / attributionComplete / toJson；
// 不随文件携带哈希函数、规则版本常量或归组逻辑（那些留 services）。
// 消费方：`diagnosis_input.dart`（落库入参持有）与 services 侧归组读数。
// ─────────────────────────────────────────────────────────────

/// 一次诊断的归因键。
class DiagnosisFingerprint {
  const DiagnosisFingerprint({
    required this.chapterHash,
    required this.promptVersion,
    required this.ruleVersion,
    this.modelId,
    this.temperatureTier,
  });

  /// 章正文哈希（同一稿多次诊断 ⇒ 同值 ⇒ 可归组）。
  final String chapterHash;

  /// 观察/诊断提示词版本（= 钉值内容的哈希）。
  final String promptVersion;

  /// 判据面版本（对应 services 侧 `kDiagnosisRuleVersion` 常量）。
  final String ruleVersion;

  /// 模型名（拿不到 ⇒ null，**不写假值**）。
  final String? modelId;

  /// 温度档（`standard/low/deep/off` 等；拿不到 ⇒ null）。
  final String? temperatureTier;

  static const String _unknown = 'unknown';

  /// 归组键（五维，缺失维按 `unknown` 参与）。
  ///
  /// 为什么要让 unknown 参与而不是排除：排除会让「未归因的轮次」散落成单例组，
  /// 读数看起来「每组只有 1 轮」，反而隐藏了噪声问题。
  String get key => [
    chapterHash,
    promptVersion,
    ruleVersion,
    modelId ?? _unknown,
    temperatureTier ?? _unknown,
  ].join('|');

  /// 五维是否齐（false ⇒ 该组结论只可作「同章同版本」读数，不可归因到模型/温度）。
  bool get attributionComplete => modelId != null && temperatureTier != null;

  Map<String, Object?> toJson() => {
    'chapterHash': chapterHash,
    'promptVersion': promptVersion,
    'ruleVersion': ruleVersion,
    if (modelId != null) 'modelId': modelId,
    if (temperatureTier != null) 'temperatureTier': temperatureTier,
  };
}
