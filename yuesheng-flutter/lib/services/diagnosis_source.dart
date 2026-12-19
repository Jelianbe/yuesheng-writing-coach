// ─────────────────────────────────────────────────────────────
// diagnosis_source — 待诊断文本单一值对象（T-20261219-05 · AC-1）
//
// 由来：此前正文有四个入口（引用注入 / 设定注入 / 世界观注入 /
// `resolveMaterialText` 兜底），四个下游各挑一个源 ⇒ 一次注入返回 null，
// 四个同时饿死，且代码里看不出它们同源。本文件把待诊断文本收敛成一个
// 值对象：注入层构造一次，观察层四下游（materialText / quoteBasisFromSources /
// _probeAnchors / hasDiagnosisSource）只从它取值，不再各自兜底。
//
// 边界：不改来源闸 OR 语义；不改 prompt 文本 / 观察 / 分块逻辑。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/diagnosis_fingerprint.dart'
    show shortHashOf;
import 'package:writingcoach/services/error_handler.dart' show ErrorHandler;
import 'package:writingcoach/services/evidence_in_chapter.dart'
    show ChapterFingerprint, chapterFingerprintOf;
import 'package:writingcoach/services/syndrome_quote_marking.dart'
    show QuoteBasis, QuoteBasisSource;

/// 待诊断文本来源（与来源闸留痕同词：`binding | reference | material`）。
enum DiagnosisSourceOrigin {
  /// 会话绑定手稿 / 章节。
  binding,

  /// 会话挂载引用（chapter 主引用）。
  reference,

  /// 本轮运行时材料（`SendMessageOptions.chapterFullText`）。
  material,
}

extension DiagnosisSourceOriginX on DiagnosisSourceOrigin {
  /// 落库 / 日志字符串值（与来源闸 `pass=` 留痕同词）。
  String get code => switch (this) {
    DiagnosisSourceOrigin.binding => 'binding',
    DiagnosisSourceOrigin.reference => 'reference',
    DiagnosisSourceOrigin.material => 'material',
  };
}

/// 空文本构造失败（AC-3）：构造期 `text.trim()` 为空 ⇒ 上抛；
/// 由边界层（Repository / LLM Client / 表单层）转成一次明确的失败留痕，
/// 下游不得再写「取不到就返回空」的兜底。
class DiagnosisSourceEmpty implements Exception {
  DiagnosisSourceEmpty({required this.stage, this.origin, this.message});

  /// 失败发生阶段（如 `diagnosis` / `observation`）。
  final String stage;

  /// 尝试构造时标注的来源；构造前未知可为 null。
  final DiagnosisSourceOrigin? origin;

  /// 失败说明（可读，不进 prompt）。
  final String? message;

  @override
  String toString() =>
      'DiagnosisSourceEmpty(stage=$stage, '
      'origin=${origin?.code ?? 'none'}, message=$message)';
}

/// 待诊断文本单一值对象（AC-1）。
///
/// 由注入层构造一次；观察层四个下游只从它取值。字段：
///   · `text`  — 待诊断正文（原样透传，构造期校验非空白）；
///   · `origin`— 来源类别 `binding | reference | material`；
///   · `hash`  — 正文稳定短哈希（同稿同值，供归组 / 对账）；
///   · `integrity` — 正文首尾双指纹（入参完整性只读描述符）。
class DiagnosisSource {
  DiagnosisSource({
    required this.text,
    required this.origin,
    String stage = 'diagnosis',
  }) : hash = shortHashOf(text.trim(), len: 12),
       integrity = chapterFingerprintOf(text) {
    if (text.trim().isEmpty) {
      throw DiagnosisSourceEmpty(
        stage: stage,
        origin: origin,
        message: '待诊断文本为空白',
      );
    }
  }

  /// 待诊断正文（原样透传；空文本在构造期 fail-fast，不落空串）。
  final String text;

  /// 来源类别：`binding | reference | material`。
  final DiagnosisSourceOrigin origin;

  /// 正文稳定短哈希（12 位十六进制；同文本恒同值）。
  final String hash;

  /// 正文首尾双指纹（首段 / 末段 20 字，去空白取）。
  final ChapterFingerprint integrity;

  /// 回比基准（`QuoteBasis`），由本值对象派生；无第二条取数路径。
  QuoteBasis get quoteBasis => QuoteBasis(
    text: text,
    source: origin == DiagnosisSourceOrigin.material
        ? QuoteBasisSource.chapterFull
        : QuoteBasisSource.chapter,
  );
}

/// 由「已取到的候选正文」构造 [DiagnosisSource]（T-20261219-09）。
///
/// 各取数路径只负责「按会话绑定 / 引用类型取哪一列」；取到文本之后的
/// trim / 空判 / hash 全部由本入口与 [DiagnosisSource] 统一，不再各自兜底。
/// 候选文本 trim 为空 ⇒ 返回 null（交来源闸 / 调用方裁决）；构造期空文本抛
/// [DiagnosisSourceEmpty]，在此捕获并留痕（stage / origin 入 context）。
DiagnosisSource? diagnosisSourceFromText(
  String? raw, {
  required DiagnosisSourceOrigin origin,
  String stage = 'diagnosis',
}) {
  final candidate = raw?.trim() ?? '';
  if (candidate.isEmpty) return null;
  try {
    return DiagnosisSource(text: raw!, origin: origin, stage: stage);
  } on DiagnosisSourceEmpty catch (e, st) {
    ErrorHandler.instance.captureError(
      level: 'error',
      category: 'diagnosis',
      message: '[T-20261219-09] 待诊断文本为空，本轮诊断不提交',
      context: <String, dynamic>{
        'stage': e.stage,
        'origin': e.origin?.code ?? 'none',
        'message': e.message,
      },
      stack: st.toString(),
    );
  }
  return null;
}

/// 注入层唯一构造入口（AC-1）。
///
/// 优先级：会话挂载引用章正文（`reference`）→ 本轮运行时材料（`material`）。
/// 两者皆空 ⇒ 返回 null（交来源闸裁决；下游不得再兜底返回空）。
/// 候选文本 trim 为空 ⇒ 不构造、返回 null；绕过本入口直接 [DiagnosisSource]
/// 构造空文本会抛 [DiagnosisSourceEmpty]（AC-3）。
///
/// 边界层 fail-fast 留痕（AC-3）：构造期若抛 [DiagnosisSourceEmpty]，在
/// [diagnosisSourceFromText] 转成一次明确的错误日志（stage / origin 入 context），
/// 再返回 null 交闸拦截；下游不再写「取不到就返回空」的兜底。
DiagnosisSource? diagnosisSourceFromInjection({
  String? chapterContent,
  String? chapterFullText,
  String stage = 'diagnosis',
}) {
  final reference = diagnosisSourceFromText(
    chapterContent,
    origin: DiagnosisSourceOrigin.reference,
    stage: stage,
  );
  if (reference != null) return reference;
  return diagnosisSourceFromText(
    chapterFullText,
    origin: DiagnosisSourceOrigin.material,
    stage: stage,
  );
}
