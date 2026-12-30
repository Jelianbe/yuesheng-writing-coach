// ─────────────────────────────────────────────────────────────
// diagnosis_summary_card_payload — 诊断摘要卡 DTO + 写卡入口（批 1）
//
// 从 message_card_service 拆出：摘要卡 Payload / 剧情层观察条目 / 落库入口，
// 既有症候 DTO [DiagnosisSyndromeCard] 仍复用 message_card_service，不重定义。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import '../../data/repositories/session_repository.dart';
import '../cross_chapter_character_audit.dart';
import '../cross_chapter_ledger.dart';
import '../diagnosis_outcome.dart';
import '../discovery_card_payload.dart';
import '../learner_text_scrubber.dart';
import '../message_card_service.dart' show DiagnosisSyndromeCard;

/// 双写 key 容错读取 —— 先 camel 后 snake；空串归一为 null。
String? _firstNonEmpty(Object? primary, Object? fallback) {
  if (primary is String && primary.isNotEmpty) return primary;
  if (fallback is String && fallback.isNotEmpty) return fallback;
  return null;
}

/// `string[]` 容错读取（T-20261219-21）：非数组 / 元素含非 String ⇒ null；
/// 逐条 trim、丢空串后为空 ⇒ null（空列表与缺键同义，渲染面不造空区）。
List<String>? _stringListOrNull(Object? raw) {
  if (raw is! List) return null;
  if (raw.any((e) => e is! String)) return null;
  final items = raw
      .cast<String>()
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();
  return items.isEmpty ? null : items;
}

/// 解析观察数据状态：**只认显式值，缺键 / 未知值一律 [kObservationStatusUnknown]**。
/// T-20261210-11（舰长 2026-12-10 裁）：缺键**不许**按条目数回推 —— 那等于用
/// observations 伪造 observationStatus（「有数据但全被硬拦」会退化成「本轮无数据」）。
String _observationStatusFromJson(Object? raw) {
  if (raw == kObservationStatusAbsent) return kObservationStatusAbsent;
  if (raw == kObservationStatusPresent) return kObservationStatusPresent;
  if (raw == kObservationStatusUnavailable) {
    return kObservationStatusUnavailable;
  }
  return kObservationStatusUnknown;
}

/// 剧情层观察数据状态（落库 / 往返字符串，稳定不随文案改）。
/// present = 窗口内有观察记录（数组可为空：属「有数据无条目」，不是「无数据」）；
/// absent = 真无记录；unavailable = 观察尝试失败（原因落 `observationIssue`，
/// 与「真没观察」分开说）；unknown = 落库契约缺该字段（只在**读**侧出现，读侧不猜；
/// 写侧必须显式写四值之一）。
const String kObservationStatusPresent = 'present';
const String kObservationStatusAbsent = 'absent';
const String kObservationStatusUnavailable = 'unavailable';
const String kObservationStatusUnknown = 'unknown';

/// 观察尝试失败分型（落库 / 往返字符串，稳定不随文案改）。
///
/// [kObservationIssueNoMarker] = 无 `[YS_EDITOR]` 块 / 块内 JSON 不合规；
/// [kObservationIssueTruncated] = 响应被截断（缺结束标记或 length 超限）；
/// [kObservationIssueError] = 调用链路异常（网络 / 配置 / 解析抛错）；
/// [kObservationIssueNoSource] = 本轮没取到章正文，观察未跑（无材料可观察）。
const String kObservationIssueNoMarker = 'no_marker';
const String kObservationIssueTruncated = 'truncated';
const String kObservationIssueError = 'error';
const String kObservationIssueNoSource = 'no_source';

/// 空态已批文案常量（**已批复，逐字不可改；改字须重新报批**）。
///
/// 授权来源：舰长 2026-12-06 批复 A1 / B1，报批稿
/// `.ai/tmp/2026-12-06-报批-T-20261206-05-空态文案.md`。
/// [kPlotObservationAbsentPlaceholder] 对应「本轮无剧情观察」（无数据）；
/// [kPlotObservationClearPlaceholder] 对应「本轮剧情无异常」（有数据无条目）。
const String kPlotObservationAbsentPlaceholder = '本章暂无剧情观察记录';

/// 观察仍在异步生成时的等待文案（回执 §二十五）：观察是异步尾任务，卡片先出屏、
/// 25–40s 后才回填。窗口内沿用「暂无」就是把「还没跑完」说成「没有」。
const String kPlotObservationPendingPlaceholder = '剧情观察生成中（约 30–60 秒）';

/// 等待窗口（比 `kEntryObservationBackfillTimeout` 2 min 留 30s 余量）。
const Duration kPlotObservationPendingWindow = Duration(seconds: 150);
const String kPlotObservationClearPlaceholder = '本章剧情暂无明显可留意之处';

/// 失败分型文案（T-20261208-06 卡面 AC1/AC4 批，逐字不可改）。
///
/// [kPlotObservationNoMarkerPlaceholder] 格式不合规；
/// [kPlotObservationTruncatedPlaceholder] 被截断；
/// [kPlotObservationErrorPlaceholder] 调用失败；
/// [kPlotObservationNoSourcePlaceholder] 本轮没取到章正文，观察未跑（U1 已批）。
const String kPlotObservationNoMarkerPlaceholder = '本章未取得剧情观察（格式不合规）';
const String kPlotObservationTruncatedPlaceholder = '本章剧情观察被截断，内容可能不完整';
const String kPlotObservationErrorPlaceholder = '本章未取得剧情观察（调用失败）';
const String kPlotObservationNoSourcePlaceholder = '本轮没取到章正文，剧情观察未跑';

/// 摘要卡 / 详情面板内的剧情层观察条目（批 1 · 裁点 1 乙：观察表接入）。
///
/// 数据源：`editor_observation` 表该 session 最近一条记录的 observations 数组；
/// `tier` 由 `classifyObservationTier` 归类（watch / keep / style）。本类只做透传，
/// 不产出新判断。空字段不渲染（数据诚实，与既有症候 DTO 同一约定）。
class DiagnosisObservationCard {
  final String dimension;
  final String dimensionName;
  final String phenomenon;
  final List<String> evidence;
  final String readerImpact;
  final String tier;

  /// 判据标签的原生事实（设计稿 §4.2：条目上屏要带「违背意图」「显著」）。
  /// 2026-12-08 补：只透传模型的 `intent_alignment` / `observation_visibility`，不新增判断。
  final String intentAlignment;
  final String visibility;

  const DiagnosisObservationCard({
    required this.dimension,
    required this.dimensionName,
    required this.phenomenon,
    required this.readerImpact,
    required this.tier,
    this.evidence = const [],
    this.intentAlignment = '',
    this.visibility = '',
  });

  factory DiagnosisObservationCard.fromJson(Map<String, dynamic> json) {
    final dimName = _firstNonEmpty(
      json['dimension_name'],
      json['dimensionName'],
    );
    final impact = _firstNonEmpty(json['reader_impact'], json['readerImpact']);
    final alignment = _firstNonEmpty(
      json['intent_alignment'],
      json['intentAlignment'],
    );
    final vis = _firstNonEmpty(
      json['observation_visibility'],
      json['observationVisibility'],
    );
    return DiagnosisObservationCard(
      dimension: json['dimension'] is String ? json['dimension'] as String : '',
      dimensionName: dimName ?? '',
      phenomenon: json['phenomenon'] is String
          ? json['phenomenon'] as String
          : '',
      evidence:
          (json['evidence'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      readerImpact: impact ?? '',
      tier: (json['tier'] as String?) ?? 'style',
      intentAlignment: alignment ?? '',
      visibility: vis ?? '',
    );
  }

  /// 序列化唯一出口（读侧接受的键都在这里写出；空值不落 key）。
  ///
  /// 2026-12-10 真机取证：写侧键表曾漏 `intent_alignment` / `observation_visibility`，
  /// 落库即失、读回恒空。写侧漏键由 roundtrip 夹具反查（遍历全字段、漏写就红）。
  Map<String, dynamic> toJson() => {
    'dimension': dimension,
    'dimension_name': dimensionName,
    'phenomenon': phenomenon,
    if (evidence.isNotEmpty) 'evidence': evidence,
    if (readerImpact.isNotEmpty) 'reader_impact': readerImpact,
    'tier': tier,
    if (intentAlignment.isNotEmpty) 'intent_alignment': intentAlignment,
    if (visibility.isNotEmpty) 'observation_visibility': visibility,
  };

  /// 只换档位（`T-20261207-13` AC3 的 keep 条数上限把超限条目降回 style）。
  ///
  /// 刻意**只开放 `tier`**：其余字段都由模型原文透传，本层不做任何改写；
  /// 若哪天需要改别的字段，说明有人开始在这层造判断，须另立卡并报批。
  DiagnosisObservationCard copyWith({String? tier}) => DiagnosisObservationCard(
    dimension: dimension,
    dimensionName: dimensionName,
    phenomenon: phenomenon,
    evidence: evidence,
    readerImpact: readerImpact,
    tier: tier ?? this.tier,
    intentAlignment: intentAlignment,
    visibility: visibility,
  );
}

/// 诊断摘要卡 Payload（批 1：替代散落流内的诊断结果卡，明细迁入详情面板）。
///
/// 复用既有症候 DTO [DiagnosisSyndromeCard]（表达层，不重定义）；剧情层条目为
/// [DiagnosisObservationCard]。空值 / 空列表不落 key（沿用既有往返稳定范式）。
class DiagnosisSummaryCardPayload {
  final String conclusion;
  final int keepCount;
  final int watchCount;
  final int styleCount;
  final String diagnosisId;
  final List<DiagnosisSyndromeCard> syndromes;
  final List<DiagnosisObservationCard> observations;

  /// 本轮剧情观察数据状态（[kObservationStatusPresent] /
  /// [kObservationStatusAbsent] / [kObservationStatusUnavailable]）。
  /// 读侧缺键 ⇒ [kObservationStatusUnknown]（不推默认，见
  /// `_observationStatusFromJson`）；写侧恒显式落 key。
  final String observationStatus;

  /// 失败分型（[kObservationIssueNoMarker] / [kObservationIssueTruncated] /
  /// [kObservationIssueError]）；非 unavailable 态恒为 null。
  final String? observationIssue;

  /// 教练建议（方向，不是改稿）；null / 空串 ⇒ 详情建议段整体不渲染。
  final String? advice;

  /// 剧情观察**仍在异步生成**的窗口截止（epoch 秒）；null = 不在生成中。
  /// 窗口内说「生成中」，过期即使没人回填也自动回落「暂无」；回填置 null。
  final int? observationPendingUntil;

  /// 所属章节名（装配处由 sessions.chapterId → chapter.title 解析）；
  /// null / 空串 ⇒ 不落 key、详情标题回退字面「诊断详情」。
  final String? chapterTitle;

  /// 未归类发现折叠条（S3 既有 DTO 原样透传）；null ⇒ 不落 key、S0 不渲染。
  final DiscoverySectionCard? discovery;

  /// 根因（轮次级成因）；null / 空串 ⇒ 不渲染。
  final String? rootCauseAnalysis;

  /// 本轮小结（轮次级收束话语）；null / 空串 ⇒ 不渲染。
  final String? feedbackSummary;

  /// 下一步重点；null / 空串 ⇒ 不渲染。
  final String? nextFocus;

  /// T-20261219-21：本章练习项（1-3 条可勾选短句）。
  ///
  /// null / 空列表 ⇒ 不渲染该块（不造空区）。勾选态**不进本 DTO**：勾选是会话内
  /// 渲染层状态（卡面 §六 边界 3：不落库、重启即失、换章即清），写进 payload
  /// 就等于落库，与「每章重设」的产品含义冲突。
  /// 命名与 `GoalDialog`（目标字数）无关。
  final List<String>? currentGoals;

  /// 本轮被「可数事实」硬拦挡下的观察条数（T-20261210-08）。
  /// 剧情层空态显示「本章 N 条观察未通过可数校验」；N=0 走既有空态。
  final int rejectedObservationCount;

  /// 本轮被「引文必须逐字落在本章正文里」硬拦挡下的观察条数（2026-12-11）。
  ///
  /// 与 [rejectedObservationCount] 分开两个量：前者是「现象句不可数」，
  /// 后者是「引文在正文里找不到」。合并成一个数会让「哪道闸挡的」再也说不清。
  /// 剧情层空态显示「本章 N 条观察未通过引文校验」；0 走既有空态。
  final int unbackedObservationCount;

  /// 本轮引文归属为 `outline`（只落在设定/大纲材料里、不在本章正文）的观察条数。
  ///
  /// 与 [unbackedObservationCount] **分列**：`outline` 是语境错位不是编造，
  /// 混成一个数会把「错位」当「编造」统计。审计面读数，本轮不渲染文案；
  /// G8（`outlineText` 接线）未接通前本链路该值恒为 0。
  final int outlineSourcedCount;

  /// 本轮引文归属为 `crossChapter`（只落在本书别章正文、不在本章）的观察条数。
  ///
  /// T-20261215-02：单列，不进 [unbackedObservationCount] /
  /// [outlineSourcedCount] / [shortSkippedCount]。审计面读数，本轮不渲染文案。
  final int crossChapterSourcedCount;

  /// 跨片复核撤回后空态文案 / 地板提示文案（只读透传，不在此层造判断）。
  ///
  /// null / 空串 ⇒ 不渲染。取值顺序：撤回后空态优先，其次地板「可判项偏少」提示。
  final String? reviewNote;

  /// 本轮「证据全是短引文（< 4 字）」的观察条数（2026-12-11 甲案·严格版）。
  ///
  /// **只增不改**：既有 `unbackedObservationCount` 语义不变（仍只算真 not_found）。
  /// 短引文是判据口径跳过，不是编造，故单列此键供审计面读数；本轮不渲染文案。
  final int shortSkippedCount;

  /// 本轮分块诊断未解析成功的块数（R-027）。>0 才上屏「结果可能不完整」提示；
  /// 0 / 缺键 = 正常；纯 payload 往返键，不涉 drift schema。
  final int failedChunks;

  /// 诊断轮次台账（ADR-0023）：本轮走到哪一步 / 为什么 / 可救性 / 覆盖底数。
  /// null = 本轮未落台账（旧消息缺键）；纯 payload 往返键，不涉 drift schema。
  /// 重试 `_mergePayload` 必须保留本键，否则「再观察一次」会把台账抹掉。
  final DiagnosisOutcome? diagnosisOutcome;

  /// 跨章台账快照（2026-12-26）：只读无模型；null = 无数据 / 读失败 / 旧键，三者同义：
  /// 跨章行不渲染（不得读成「本书没问题」）；重试与剧情层回填必须保留本键。
  final CrossChapterLedger? crossChapter;

  /// 人物跨章取值（第 2 件）：与台账同源、独立 JSON 键；缺键 ⇒ 该行不渲染。
  final CrossChapterCharacterAudit? crossChapterCharacters;
  const DiagnosisSummaryCardPayload({
    required this.conclusion,
    required this.keepCount,
    required this.watchCount,
    required this.styleCount,
    required this.diagnosisId,
    this.syndromes = const [],
    this.observations = const [],
    this.observationStatus = kObservationStatusPresent,
    this.observationIssue,
    this.observationPendingUntil,
    this.rejectedObservationCount = 0,
    this.unbackedObservationCount = 0,
    this.outlineSourcedCount = 0,
    this.crossChapterSourcedCount = 0,
    this.shortSkippedCount = 0,
    this.failedChunks = 0,
    this.diagnosisOutcome,
    this.crossChapter,
    this.crossChapterCharacters,
    this.reviewNote,
    this.advice,
    this.chapterTitle,
    this.discovery,
    this.rootCauseAnalysis,
    this.feedbackSummary,
    this.nextFocus,
    this.currentGoals,
  });

  /// 本轮窗口内是否有观察记录（false = 无数据；区别于「有数据但无条目」）。
  bool get hasObservationData => observationStatus != kObservationStatusAbsent;

  /// 此刻是否应显示「剧情观察生成中」（未到期 true；过期为 false ⇒ 回落「暂无」）。
  bool observationPendingNow([DateTime? now]) {
    final until = observationPendingUntil;
    if (until == null) return false;
    return (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 < until;
  }

  Map<String, dynamic> _optionalObservationKeys() => {
    if (observationIssue != null && observationIssue!.isNotEmpty)
      'observationIssue': observationIssue,
    if (observationPendingUntil != null)
      'observationPendingUntil': observationPendingUntil,
  };

  /// 本轮观察尝试是否失败（失败态有独立文案与重试入口，不并入「暂无记录」）。
  bool get observationUnavailable =>
      observationStatus == kObservationStatusUnavailable;

  factory DiagnosisSummaryCardPayload.fromJson(Map<String, dynamic> json) {
    final syndromesRaw = json['syndromes'] as List<dynamic>? ?? [];
    final observationsRaw = json['observations'] as List<dynamic>? ?? [];
    return DiagnosisSummaryCardPayload(
      conclusion: json['conclusion'] is String
          ? json['conclusion'] as String
          : '',
      keepCount: (json['keepCount'] as num?)?.toInt() ?? 0,
      watchCount: (json['watchCount'] as num?)?.toInt() ?? 0,
      styleCount: (json['styleCount'] as num?)?.toInt() ?? 0,
      diagnosisId: (json['diagnosisId'] as String?) ?? '',
      syndromes: syndromesRaw
          .map(
            (e) => DiagnosisSyndromeCard.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
      observations: observationsRaw
          .map(
            (e) => DiagnosisObservationCard.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
      observationStatus: _observationStatusFromJson(json['observationStatus']),
      observationIssue: _firstNonEmpty(json['observationIssue'], null),
      observationPendingUntil: (json['observationPendingUntil'] as num?)
          ?.toInt(),
      rejectedObservationCount:
          (json['rejectedObservationCount'] as num?)?.toInt() ??
          (json['rejected_observation_count'] as num?)?.toInt() ??
          0,
      unbackedObservationCount:
          (json['unbackedObservationCount'] as num?)?.toInt() ??
          (json['unbacked_observation_count'] as num?)?.toInt() ??
          0,
      outlineSourcedCount: (json['outlineSourcedCount'] as num?)?.toInt() ?? 0,
      crossChapterSourcedCount:
          (json['crossChapterSourcedCount'] as num?)?.toInt() ??
          (json['cross_chapter_sourced_count'] as num?)?.toInt() ??
          0,
      shortSkippedCount: (json['shortSkipped'] as num?)?.toInt() ?? 0,
      failedChunks: (json['failedChunks'] as num?)?.toInt() ?? 0,
      diagnosisOutcome: DiagnosisOutcome.fromJson(
        json['diagnosisOutcome'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(json['diagnosisOutcome'] as Map)
            : null,
      ),
      crossChapter: CrossChapterLedger.fromJson(json['crossChapter']),
      crossChapterCharacters: CrossChapterCharacterAudit.fromJson(
        json['crossChapterCharacters'],
      ),
      reviewNote: _firstNonEmpty(json['reviewNote'], null),
      advice: _firstNonEmpty(json['advice'], null),
      chapterTitle: _firstNonEmpty(json['chapterTitle'], json['chapter_title']),
      discovery: json['discovery'] is Map
          ? DiscoverySectionCard.fromJson(
              Map<String, dynamic>.from(json['discovery'] as Map),
            )
          : null,
      rootCauseAnalysis: _firstNonEmpty(
        json['rootCauseAnalysis'],
        json['root_cause_analysis'],
      ),
      feedbackSummary: _firstNonEmpty(
        json['feedbackSummary'],
        json['feedback_summary'],
      ),
      nextFocus: _firstNonEmpty(json['nextFocus'], json['next_focus']),
      currentGoals: _stringListOrNull(
        json['currentGoals'] ?? json['current_goals'],
      ),
    );
  }

  Map<String, dynamic> toJson() {
    final trimmedAdvice = advice?.trim();
    final trimmedChapter = chapterTitle?.trim();
    final trimmedRootCause = rootCauseAnalysis?.trim();
    final trimmedFeedback = feedbackSummary?.trim();
    final trimmedNextFocus = nextFocus?.trim();
    final trimmedReviewNote = reviewNote?.trim();
    return {
      'conclusion': conclusion,
      'keepCount': keepCount,
      'watchCount': watchCount,
      'styleCount': styleCount,
      'diagnosisId': diagnosisId,
      if (syndromes.isNotEmpty)
        'syndromes': syndromes.map((s) => s.toJson()).toList(),
      if (observations.isNotEmpty)
        'observations': observations.map((o) => o.toJson()).toList(),
      // T-20261210-11：状态恒写（含 present），否则空条目卡往返退化成 absent。
      'observationStatus': observationStatus,
      ..._optionalObservationKeys(),
      if (rejectedObservationCount > 0)
        'rejectedObservationCount': rejectedObservationCount,
      if (unbackedObservationCount > 0)
        'unbackedObservationCount': unbackedObservationCount,
      if (outlineSourcedCount > 0) 'outlineSourcedCount': outlineSourcedCount,
      if (crossChapterSourcedCount > 0)
        'crossChapterSourcedCount': crossChapterSourcedCount,
      if (shortSkippedCount > 0) 'shortSkipped': shortSkippedCount,
      if (failedChunks > 0) 'failedChunks': failedChunks,
      if (diagnosisOutcome != null)
        'diagnosisOutcome': diagnosisOutcome!.toJson(),
      if (crossChapter != null) 'crossChapter': crossChapter!.toJson(),
      if (crossChapterCharacters != null)
        'crossChapterCharacters': crossChapterCharacters!.toJson(),
      if (trimmedReviewNote != null && trimmedReviewNote.isNotEmpty)
        'reviewNote': trimmedReviewNote,
      if (trimmedAdvice != null && trimmedAdvice.isNotEmpty)
        'advice': trimmedAdvice,
      if (trimmedChapter != null && trimmedChapter.isNotEmpty)
        'chapterTitle': trimmedChapter,
      if (discovery != null) 'discovery': discovery!.toJson(),
      if (trimmedRootCause != null && trimmedRootCause.isNotEmpty)
        'rootCauseAnalysis': trimmedRootCause,
      if (trimmedFeedback != null && trimmedFeedback.isNotEmpty)
        'feedbackSummary': trimmedFeedback,
      if (trimmedNextFocus != null && trimmedNextFocus.isNotEmpty)
        'nextFocus': trimmedNextFocus,
      if (goals.isNotEmpty) 'currentGoals': goals,
    };
  }

  /// 本章练习项写侧净化（T-20261219-21）：逐条 trim、丢空串、丢非 String；
  /// 全空 ⇒ 不落 key（与 `nextFocus` 的「空串不落 key」同口径，往返稳定）；
  /// 逐条走 [scrubLearnerText]（2026-12-30：练习项自由文本里的 P 码会上屏）。
  List<String> get goals {
    final raw = currentGoals;
    if (raw == null) return const [];
    return raw
        .whereType<String>()
        .map((e) => scrubLearnerText(e.trim()))
        .where((e) => e.isNotEmpty)
        .toList();
  }
}

/// 插入诊断摘要卡（与 `insertDiagnosisResultCard` 同形）。
///
/// 卡片以 system 角色 + `diagnosis_summary` 类型写入 messages 表，content 为
/// JSON 字符串，渲染端按 messageType 分派到摘要卡组件。
Future<String> insertDiagnosisSummaryCard(
  SessionRepository sessionRepo,
  String sessionId,
  DiagnosisSummaryCardPayload payload,
) async {
  final messageId = await sessionRepo.addMessage(
    sessionId,
    'system',
    jsonEncode(payload.toJson()),
    messageType: 'diagnosis_summary',
  );
  return messageId;
}
