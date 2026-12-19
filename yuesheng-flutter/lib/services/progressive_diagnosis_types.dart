// ─────────────────────────────────────────────────────────────
// progressive_diagnosis_types — 分块诊断的数据清单 / 类型层（T-20261219-06 · ADR-0023）
//
// B 路线「拆数据清单」（门禁 10 / AGENTS §4-7 合法先例：skill_registry、
// syndrome_registry）：只搬类型与常量，不切函数体、不改任何实现。原文件
// `export` 本文件 ⇒ 既有 `import progressive_diagnosis.dart` 的消费者符号照旧。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/diagnosis_outcome.dart';
import 'package:writingcoach/types/teaching_types.dart' show ParsedExclusion;

/// 单块失败原因码：重试后 content 仍为空——推理型模型把 max_tokens 预算
/// 全部耗在 reasoning 上（ADR-C80 §1.2 探针实证）。
const String kChunkFailureEmptyContent = 'empty_content';

/// 单块失败原因码：调用抛异常（网络 / 超时等）。
const String kChunkFailureException = 'exception';

/// 非空内容但解不出 JSON（自然语言 / 截断 / 非 JSON）；合法零症候 `notes: []` 是另一态。
const String kChunkFailureJsonInvalid = 'chunk_json_invalid';

/// 合法 JSON 缺 `notes` 键，或 `notes` 不是 List（结构不符契约）。
const String kChunkFailureNotesMissing = 'notes_missing';

/// 单块识别到的一条症候笔记
class ChunkNote {
  final String syndromeId;
  final String description;
  final List<String> evidence;
  final String severity; // L1 / L2 / L3

  /// ★ 分片阶段**判不了**这条（依赖片段外信息），交由 merge 裁决
  /// （2026-10-21，ADR-C153 §2）。缺省 false。
  ///
  /// 为什么需要它：`_kChunkWindowBoundary` 让模型承认「看不到片段之外」，
  /// 但承认之后必须**有地方放**。若只有文字声明没有结构化字段，merge 阶段读到的
  /// 仍是一堆肯定结论 —— 声明 ≠ 生效（同族：例外写进手册但分块链不加载）。
  ///
  /// 与 merge 侧 `pending_context` 的关系：两者是**同一语义的两端**——
  /// 本字段标「我现在判不了」，`pending_context` 标「我合并后仍判不了」。
  /// 缺了本字段，后者就没有输入源。
  final bool uncertain;

  /// ★ 分片阶段**判了否**这条近邻（T-20261024-06 形态甲，2026-10-30）。
  ///
  /// 与 [uncertain] 是**同一类留痕的两端**——[uncertain] 标「判不了」（依赖
  /// 片段外信息），本字段标「在本片可自证范围内，这条近邻查过、判定不成立」。
  /// 缺了它，分片侧模型逐块诊断时的「排除判断」不落盘，merge 长期视图拿不到
  /// 「本轮还考虑过什么」——与 uncertain 不带则丢失去同族（ADR-C153 §3）。
  ///
  /// 语义 ≠ confirmationStatus='rejected'（报过、弱证据退回）——本字段是
  /// **从未报出、判了否**的轮次级记录，不得写入 activeProblems（设计批 §4.2 B4）。
  /// 形状复用轮次级 [ParsedExclusion]（{syndromeId, reason}，不输出 name）。
  final List<ParsedExclusion> excluded;

  /// ★ 分片援引例外条款时的原文依据（T-20261025-10 Q2 丙，2026-10-31 舰长批）。
  ///
  /// 形状从「单个 span」改为「逐字引文数组」：现役 P003 例外要求**同时摘引
  /// 切换前、切换后两条句子**并分别指认感知者，单区间装不下。省略与 `[]`
  /// 同义（= 未指认），不造第三种「显式无」。
  ///
  /// 解析侧（[_parseChunkNotes]）逐条断言「是本块原文子串」：不成立只丢该条
  /// 引文并在 description 留痕，**不丢整条 note**（否则「例外不成立」会被
  /// 误升级成「这条没报」）。
  final List<String> exceptionQuotes;

  const ChunkNote({
    required this.syndromeId,
    required this.description,
    required this.evidence,
    required this.severity,
    this.uncertain = false,
    this.excluded = const [],
    this.exceptionQuotes = const [],
  });
}

/// 单块分析结果
class ChunkAnalysisResult {
  final int chunkIndex;
  final List<ChunkNote> notes;
  final bool success;

  /// 失败原因码（success=true 时恒为 null，ADR-C80）：[kChunkFailureEmptyContent] /
  /// [kChunkFailureException] / [kChunkFailureJsonInvalid] / [kChunkFailureNotesMissing]。
  final String? failureReason;

  const ChunkAnalysisResult({
    required this.chunkIndex,
    required this.notes,
    required this.success,
    this.failureReason,
  });
}

// ── W-15-A：分块覆盖区间（验收②「分块路径记录每块覆盖范围」）──

/// 单块在**原文**中的字符区间 [start, end)。
///
/// overlap 区间 = 相邻两块区间的交集；`located=false` 表示定位失败
/// （防御位：分块文本按构造必是原文子串，理论不可达；失败时区间无意义，
/// 消费方不得用它渲染「覆盖原文」标注）。
class ChunkCoverage {
  final int index;
  final int start;
  final int end;
  final bool located;

  const ChunkCoverage({
    required this.index,
    required this.start,
    required this.end,
    this.located = true,
  });

  bool get isValid => located && end > start;
}

/// runProgressiveDiagnosis 返回值
class ProgressiveResult {
  final String fullContent;
  final int chunkCount;
  final int failedChunks;

  /// W-15-A：各分块在原文中的覆盖区间（验收②）。空 = 旧调用方未传（兼容）。
  final List<ChunkCoverage> chunkCoverage;

  /// 分块归因底数（ADR-0023）。`null` = 未走分块链路；默认 null 兼容旧调用方。
  final ChunkDiagnosisBreakdown? breakdown;

  const ProgressiveResult({
    required this.fullContent,
    required this.chunkCount,
    required this.failedChunks,
    this.chunkCoverage = const [],
    this.breakdown,
  });
}
