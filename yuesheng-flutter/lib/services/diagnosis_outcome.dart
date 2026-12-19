// ─────────────────────────────────────────────────────────────
// diagnosis_outcome — 诊断轮次失败台账值对象（T-20261219-06 · ADR-0023）
//
// 由来：失败语义此前散在六个出口（解析拒绝 / 分块失败 / 观察失败 /
// 来源闸 / 复核撤回 / 发送失败），彼此不通，没有任何曲线能回答
// 「这周诊断残缺多少次、因为什么」。本文件是台账的唯一值对象：
// 一条 outcome 记本轮走到哪一步（stage）、为什么（reasonCode）、
// 结构性可救性（recoverable）与覆盖底数（coverage）。
//
// 落点：承载本轮诊断的那条 Message.content 的 JSON 可选键 `diagnosisOutcome`
// （ADR-0023 §4）。不新增 drift 表 / 列，不碰 database.dart 与迁移。
//
// 边界：不改六个出口的判定语义；reasonCode 只存既有码值族前缀，
// 不塞自由文本 / 模型输出 / 异常原文（异常原文只进 error_logs）。
// ─────────────────────────────────────────────────────────────

import 'decode_guard.dart';

/// 分块轮次归因底数（ADR-0023 §3.4）：尝试块数 + 逐码失败块数计数。
///
/// 纯数据搬运：判定语义仍归分块链路，本类不重新分类。`null` = 未走分块
/// 链路（短链路单次诊断），读侧不得把缺省空集当成「块全部成功」。
class ChunkDiagnosisBreakdown {
  const ChunkDiagnosisBreakdown({
    this.attemptedChunks = 0,
    this.failureReasons = const {},
  });

  /// 本轮分块尝试数（= ProgressiveResult.chunkCount）。
  final int attemptedChunks;

  /// 逐码失败块数：键 = 既有分块失败原因常量，值 = 该码失败块数。
  /// 码值逐字取自既有常量，不新造词。
  final Map<String, int> failureReasons;

  /// 失败块总数 = 各码计数之和（builder 回算 payload / coverage 的
  /// `failedChunks` 用；不再沿链路单传一个独立 int）。
  int get failedChunkCount => failureReasons.values.fold(0, (a, b) => a + b);
}

/// 本轮走到哪一步就停了（封闭枚举，按出口顺序排；不允许自由字符串）。
///
/// 与 ADR-0023 §3.1 一一对应：
///   · [precheck] 意图 / 空响应 / 来源闸之前的早退；
///   · [parse]    解析阶段拒绝（12 个拒绝码）；
///   · [chunk]    分块诊断部分失败（4 个块失败码）；
///   · [observe]  观察层失败（`observationIssue`）；
///   · [review]   整章复核撤回；
///   · [commit]   提交 / 落库失败（含 SafeRun 降级）；
///   · [send]     发送 / 流式失败；
///   · [ok]       本轮完整走完（成功也写）。
class DiagnosisOutcomeStage {
  const DiagnosisOutcomeStage._();

  static const String precheck = 'precheck';
  static const String parse = 'parse';
  static const String chunk = 'chunk';
  static const String observe = 'observe';
  static const String review = 'review';
  static const String commit = 'commit';
  static const String send = 'send';
  static const String ok = 'ok';

  /// 封闭全集（解析侧只认这份白名单）。
  static const List<String> all = [
    precheck,
    parse,
    chunk,
    observe,
    review,
    commit,
    send,
    ok,
  ];

  /// 坏值 / 缺键 ⇒ 返回 null（不合成默认 `ok`）；调用侧按 ADR-0023 §5 留痕。
  static String? fromCode(Object? raw) =>
      raw is String && all.contains(raw) ? raw : null;
}

/// 一轮覆盖底数（ADR-0023 §3.4）：回算三列（chapterChars / failedChunks /
/// observationIssue）+ 分块尝试数 / 症候数 / 重试次数 / 次因码。
///
/// `secondary` 只作诊断用，不进主计数；最多 3 条。空值 / 缺键读回默认 0 / null。
class DiagnosisOutcomeCoverage {
  const DiagnosisOutcomeCoverage({
    this.chapterChars = 0,
    this.attemptedChunks = 0,
    this.failedChunks = 0,
    this.syndromeCount = 0,
    this.observationIssue,
    this.retries,
    this.secondary = const [],
  });

  /// 本轮 `DiagnosisSource.text` 的去空白字数（非 hash；口径见 ADR §9）。
  final int chapterChars;

  /// 本轮分块尝试数（取 ProgressiveResult 既有字段）。
  final int attemptedChunks;

  /// 本轮分块未解析成功的块数（取 ProgressiveResult 既有字段）。
  final int failedChunks;

  /// 本轮落库症候数（ParsedDiagnosis）。
  final int syndromeCount;

  /// `_classifyIssue` 原值；null 表示未观察 / 无问题。
  final String? observationIssue;

  /// 本轮同会话重试次数。**null = 本轮无真值来源**（既有重试入口计数尚未接
  /// 台账）：按 ADR-0023 §12「缺值记 null 而非 0」的纪律，不输出该键，读侧
  /// 不得把 null 当成「重试过 0 次」。
  final int? retries;

  /// 同时命中的次因码（≤3 条），只作诊断用，不进主计数。
  final List<String> secondary;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chapterChars': chapterChars,
    'attemptedChunks': attemptedChunks,
    'failedChunks': failedChunks,
    'syndromeCount': syndromeCount,
    if (observationIssue != null) 'observationIssue': observationIssue,
    if (retries != null) 'retries': retries,
    if (secondary.isNotEmpty) 'secondary': secondary,
  };

  factory DiagnosisOutcomeCoverage.fromJson(Map<String, dynamic> json) {
    final issue = json['observationIssue'];
    final secondary =
        (json['secondary'] as List?)?.map((e) => e.toString()).toList() ??
        const <String>[];
    return DiagnosisOutcomeCoverage(
      chapterChars: (json['chapterChars'] as num?)?.toInt() ?? 0,
      attemptedChunks: (json['attemptedChunks'] as num?)?.toInt() ?? 0,
      failedChunks: (json['failedChunks'] as num?)?.toInt() ?? 0,
      syndromeCount: (json['syndromeCount'] as num?)?.toInt() ?? 0,
      observationIssue: issue is String && issue.isNotEmpty ? issue : null,
      retries: (json['retries'] as num?)?.toInt(),
      secondary: secondary,
    );
  }
}

/// 诊断轮次台账记录（ADR-0023 §3）。
///
/// 一条 outcome 只记本轮主因；同时命中多出口时，其余原因进
/// [DiagnosisOutcomeCoverage.secondary]。`v` 为首版固定 1；加字段不升 `v`，
/// 改语义升 `v` 并在 ADR 追加一节（ADR §4）。
class DiagnosisOutcome {
  const DiagnosisOutcome({
    required this.stage,
    required this.reasonCode,
    required this.recoverable,
    required this.coverage,
    this.v = 1,
  });

  /// 本轮停在哪一步（[DiagnosisOutcomeStage] 封闭枚举）。
  final String stage;

  /// 为什么：带族前缀的码值（`parse.` / `chunk.` / `gate.` / `observe.` /
  /// `review.` / `commit.` / `send.` / `ok`），复用既有常量，不新造第二套词。
  final String reasonCode;

  /// 结构性可救性：同会话重试一次在既有机制下有可能成功 ⇒ true；本轮不可救 ⇒
  /// false；成功恒 true。不是「重试过没有」，重试次数由 coverage.retries 记。
  final bool recoverable;

  /// 本轮覆盖底数（回算依据）。
  final DiagnosisOutcomeCoverage coverage;

  /// 版本键：首版固定 1。
  final int v;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'stage': stage,
    'reasonCode': reasonCode,
    'recoverable': recoverable,
    'coverage': coverage.toJson(),
    'v': v,
  };

  /// stage 与 reasonCode 族前缀的对应（ADR-0023 §3.1/§3.2）：`ok` 无前缀，
  /// 其余族前缀与 stage 一一对应；`precheck` 对应 `gate.` 族。
  static const Map<String, String> _stagePrefix = {
    DiagnosisOutcomeStage.ok: '',
    DiagnosisOutcomeStage.parse: 'parse.',
    DiagnosisOutcomeStage.chunk: 'chunk.',
    DiagnosisOutcomeStage.observe: 'observe.',
    DiagnosisOutcomeStage.review: 'review.',
    DiagnosisOutcomeStage.commit: 'commit.',
    DiagnosisOutcomeStage.send: 'send.',
    DiagnosisOutcomeStage.precheck: 'gate.',
  };

  /// 从消息 content JSON 读回一条 outcome。
  ///
  /// 规则（ADR-0023 §5）：
  ///   · `json` 为 null / 非对象 ⇒ 返回 null（不抛）；
  ///   · `stage` 不在封闭枚举 ⇒ 返回 null 并经 [logDecodeFailure] 留痕
  ///     （不静默降级）；
  ///   · `reasonCode` 族前缀与 `stage` 不匹配 ⇒ 返回 null 并留痕（串族读数
  ///     会让报表按错出口归类，比缺记录更坏）；
  ///   · 缺键 / 非 JSON 读回 null，**不合成默认 `stage=ok`**（缺键伪装成功
  ///     比没有台账更坏）。
  static DiagnosisOutcome? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final stage = DiagnosisOutcomeStage.fromCode(json['stage']);
    if (stage == null) {
      logDecodeFailure(
        field: 'diagnosisOutcome.stage',
        error: ArgumentError('stage=${json['stage']} 不在封闭枚举内'),
      );
      return null;
    }
    final reasonCode = json['reasonCode'];
    if (reasonCode is! String || reasonCode.isEmpty) return null;
    if (!_reasonCodeMatchesStage(stage, reasonCode)) {
      logDecodeFailure(
        field: 'diagnosisOutcome.reasonCode',
        error: ArgumentError('reasonCode=$reasonCode 与 stage=$stage 族前缀不匹配'),
      );
      return null;
    }
    final coverageRaw = json['coverage'];
    final coverage = coverageRaw is Map<String, dynamic>
        ? DiagnosisOutcomeCoverage.fromJson(coverageRaw)
        : const DiagnosisOutcomeCoverage();
    return DiagnosisOutcome(
      stage: stage,
      reasonCode: reasonCode,
      recoverable: json['recoverable'] == true,
      coverage: coverage,
      v: (json['v'] as num?)?.toInt() ?? 1,
    );
  }

  /// 族前缀一致性：`ok` 只配无前缀 `ok`；其余必须带对应族前缀。
  static bool _reasonCodeMatchesStage(String stage, String reasonCode) {
    final prefix = _stagePrefix[stage];
    if (prefix == null) return false;
    if (prefix.isEmpty) return reasonCode == 'ok';
    return reasonCode.startsWith(prefix);
  }
}
