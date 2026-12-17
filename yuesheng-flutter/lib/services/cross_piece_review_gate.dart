// ─────────────────────────────────────────────────────────────
// cross_piece_review_gate — 跨片复核在诊断链的编排闸（读取面）
//
// 职责边界（与 `cross_piece_review.dart` 纯函数层严格分开）：
//   · 把本轮 `ParsedDiagnosis.syndromes` 映射成待复核项，收尾时跑一次复核；
//   · 撤回项只从**展示集合**剔除，落库行 / rawSyndromeIds / 审计面一律不动；
//   · 复核计数 + 撤回 id 落 KV（`xreview:<messageId>`），不新增表 / 列；
//   · 地板机制：上屏条数低于阈值只记录 + 提示，绝不自动填充、绝不补假条。
//
// 不做的事（写在这里防以后滑回去）：
//   · 不产新症候、不改引文、不判支撑判定（分别归诊断主链 / quote 闸 / 队列5）；
//   · 模型没回话的条目一律 unjudged，不默认维持；解析不出 JSON 全 unjudged；
//   · 复核失败 ⇒ 全部 unjudged、展示不变（一条都不撤）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/services/cross_piece_review.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show DiagnosisSyndromeCard;
import 'package:writingcoach/services/syndrome_cards.dart'
    show MarkedSyndromeMap, backedEvidenceOnly, syndromeCardsForDisplay;
import 'package:writingcoach/services/syndrome_quote_marking.dart'
    show isVerified, unverifiedQuotesOf;
import 'package:writingcoach/types/teaching_types.dart';

/// 地板阈值：每章最后实际上屏条数低于此值只记录 + 提示，绝不自动填充。
const int kObservationFloor = 3;

/// 复核一次调用给足的 max_tokens（推理模型 reasoning 会吃 token；实测 900 被吃光）。
const int kCrossPieceReviewMaxTokens = 4096;

/// KV key 前缀：`xreview:<messageId>`。
const String kXreviewKeyPrefix = 'xreview:';

/// 地板 Breach 事件名（新事件名；不动 schema、不加列）。
const String kFloorBreachEvent = 'observation_floor_breach';

/// 复核闸编排结果（读取面只消费 [withdrawnSyndromeIds]；其余进 KV / 日志）。
class CrossPieceReviewGateResult {
  const CrossPieceReviewGateResult({
    required this.withdrawnSyndromeIds,
    required this.total,
    required this.kept,
    required this.withdrawn,
    required this.unjudged,
    required this.displayedCount,
    required this.summary,
    this.withdrawnIds = const [],
    this.emptyStateCopy,
    this.floorCopy,
  });

  /// 被复核撤回、需从展示集合剔除的症候 ID（匹配 `Syndrome.syndromeId`）。
  final List<String> withdrawnSyndromeIds;

  /// 本轮全量症候条数（落库口径，不随展示剔除变化）。
  final int total;
  final int kept;
  final int withdrawn;
  final int unjudged;

  /// 复核后实际上屏条数（撤回剔除 + 既有展示侧闸后）。
  final int displayedCount;

  /// 日志口径摘要（`xreview n=6 kept=4 withdrawn=2 unjudged=0`）。
  final String summary;

  /// 复核层面的撤回项 id（`<syndromeId>#<序号>`，落 KV 留存）。
  final List<String> withdrawnIds;

  /// 撤回后展示为空但总数 >0 时的空态文案；未触发为 null。
  final String? emptyStateCopy;

  /// 地板 Breach 时的提示文案；未触发为 null。
  final String? floorCopy;
}

/// 撤回后展示为空、总数 >0 的空态文案（带条数；不得说成「没问题」）。
///
/// 返回 null 的情形：仍有上屏条目，或本轮本来就没有症候（无诊断不造空态）。
String? reviewWithdrawnEmptyCopy({
  required int displayed,
  required int total,
  required int withdrawn,
}) {
  if (displayed > 0 || total <= 0) return null;
  return '本章可判项 $total 条，其中 $withdrawn 条整章复核不成立';
}

/// 地板 Breach 提示文案（只提示偏少，不补假条）。
String observationFloorCopy(int displayed) => '本次可判项偏少（$displayed 条）';

/// 地板 / 复核事件下沉回调（测试断言事件名与条数用；生产侧落 error_logs）。
typedef CrossPieceReviewEventSink =
    void Function(String eventName, Map<String, Object?> context);

/// 进程级注册闸（与溢出 sink 同模式：装配侧注册，冻结入口只读调用）。
CrossPieceReviewGate? _reviewGate;

/// 注册 / 清除复核闸。生产由 provider 装配；测试 tearDown 复原。
void registerCrossPieceReviewGate(CrossPieceReviewGate? gate) {
  _reviewGate = gate;
}

/// 取已注册闸；未注册 ⇒ null（调用方走现状映射，行为零变化）。
CrossPieceReviewGate? get activeReviewGate => _reviewGate;

/// 复核 + 展示映射结果：上屏卡片 + 复核层备注（空态 / 地板提示，null 不渲染）。
class ReviewedCards {
  const ReviewedCards({required this.cards, this.note});

  final List<DiagnosisSyndromeCard> cards;
  final String? note;
}

/// 复核 + 展示映射一站式：已注册闸走复核（撤回项只剔展示集合）；未注册回退现状映射。
///
/// [markedBySyndromeId]：本轮已落库标记（按 `syndrome_id` 对齐，T-20261215-02）。
Future<ReviewedCards> resolveCards(
  String messageId,
  ParsedDiagnosis diagnosis,
  String? chapterText, {
  MarkedSyndromeMap? markedBySyndromeId,
}) async {
  final gate = activeReviewGate;
  if (gate == null) {
    return ReviewedCards(
      cards: syndromeCardsForDisplay(
        diagnosis,
        chapterText: chapterText,
        markedBySyndromeId: markedBySyndromeId,
      ),
    );
  }
  return gate.reviewedCards(
    messageId,
    diagnosis,
    chapterText,
    markedBySyndromeId: markedBySyndromeId,
  );
}

class CrossPieceReviewGate {
  CrossPieceReviewGate({
    required LlmClient llmClient,
    AppStateRepository? appStateRepo,
    ErrorLogRepository? errorLogRepo,
    CrossPieceReviewEventSink? eventSink,
  }) : _llmClient = llmClient,
       _appStateRepo = appStateRepo,
       _errorLogRepo = errorLogRepo,
       _eventSink = eventSink;

  final LlmClient _llmClient;
  final AppStateRepository? _appStateRepo;
  final ErrorLogRepository? _errorLogRepo;
  final CrossPieceReviewEventSink? _eventSink;

  /// 诊断收尾跑一次复核。无复核项 / 正文为空 ⇒ 零调用；失败 ⇒ 全 unjudged、展示不变。
  Future<CrossPieceReviewGateResult> runOnce({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    String? chapterTitle,
    String? chapterText,
    MarkedSyndromeMap? markedBySyndromeId,
  }) async {
    final review = _buildReviewItems(
      diagnosis.syndromes,
      chapterText,
      markedBySyndromeId,
    );

    final user = buildCrossPieceReviewUser(
      chapterTitle: chapterTitle ?? '',
      chapterText: chapterText ?? '',
      items: review.items,
    );

    // 无可复核项 / 正文为空 ⇒ 零调用（不发这一次请求）。
    if (user == null) {
      return _skipResult(
        diagnosis: diagnosis,
        chapterText: chapterText,
        markedBySyndromeId: markedBySyndromeId,
      );
    }

    final expectedIds = review.items.map((i) => i.id).toList();
    final outcome = await _reviewOnce(user: user, expectedIds: expectedIds);
    return _finishReview(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      chapterText: chapterText,
      outcome: outcome,
      review: review,
      markedBySyndromeId: markedBySyndromeId,
    );
  }

  /// 复核完成后：撤回项对齐 → 持久化 KV → 装配结果（R-019 拆出）。
  Future<CrossPieceReviewGateResult> _finishReview({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? chapterText,
    required CrossPieceReviewOutcome outcome,
    required ({List<ReviewItem> items, Map<String, String> idToSyndromeId})
    review,
    MarkedSyndromeMap? markedBySyndromeId,
  }) async {
    final withdrawnReviewIds = outcome.withdrawnIds;
    final withdrawnSyndromeIds = _syndromeIdsFor(
      withdrawnReviewIds,
      review.idToSyndromeId,
    );

    await _persistKv(
      messageId: messageId,
      total: diagnosis.syndromes.length,
      outcome: outcome,
      withdrawnReviewIds: withdrawnReviewIds,
    );

    return _assembleResult(
      sessionId: sessionId,
      messageId: messageId,
      diagnosis: diagnosis,
      chapterText: chapterText,
      outcome: outcome,
      withdrawnReviewIds: withdrawnReviewIds,
      withdrawnSyndromeIds: withdrawnSyndromeIds,
      markedBySyndromeId: markedBySyndromeId,
    );
  }

  /// 装配复核输入：ReviewItem 列表 + reviewId→syndromeId 映射（R-019 拆出）。
  ({List<ReviewItem> items, Map<String, String> idToSyndromeId})
  _buildReviewItems(
    List<Syndrome> syndromes,
    String? chapterText,
    MarkedSyndromeMap? markedBySyndromeId,
  ) {
    final items = <ReviewItem>[];
    final idToSyndromeId = <String, String>{};
    _buildItems(
      syndromes,
      items,
      idToSyndromeId,
      chapterText,
      markedBySyndromeId,
    );
    return (items: items, idToSyndromeId: idToSyndromeId);
  }

  /// reviewId → syndromeId（复核撤回项对齐展示集合；R-019 拆出）。
  List<String> _syndromeIdsFor(
    List<String> reviewIds,
    Map<String, String> idToSyndromeId,
  ) => reviewIds
      .map((id) => idToSyndromeId[id])
      .whereType<String>()
      .toSet()
      .toList();

  /// 复核 + 展示映射一站式：撤回项只从展示集合剔除，落库集合不变。
  Future<ReviewedCards> reviewedCards(
    String messageId,
    ParsedDiagnosis diagnosis,
    String? chapterText, {
    MarkedSyndromeMap? markedBySyndromeId,
  }) async {
    final result = await runOnce(
      sessionId: messageId,
      messageId: messageId,
      diagnosis: diagnosis,
      chapterTitle: null,
      chapterText: chapterText,
      markedBySyndromeId: markedBySyndromeId,
    );
    final cards = syndromeCardsForDisplay(
      diagnosis,
      chapterText: chapterText,
      withdrawnIds: result.withdrawnSyndromeIds,
      markedBySyndromeId: markedBySyndromeId,
    );
    final note = result.emptyStateCopy ?? result.floorCopy;
    return ReviewedCards(cards: cards, note: note);
  }

  /// 复核完成后装配结果：上屏条数 / 地板事件 / 空态文案 / 汇总计数。
  Future<CrossPieceReviewGateResult> _assembleResult({
    required String sessionId,
    required String messageId,
    required ParsedDiagnosis diagnosis,
    required String? chapterText,
    required CrossPieceReviewOutcome outcome,
    required List<String> withdrawnReviewIds,
    required List<String> withdrawnSyndromeIds,
    MarkedSyndromeMap? markedBySyndromeId,
  }) async {
    final cards = syndromeCardsForDisplay(
      diagnosis,
      chapterText: chapterText,
      withdrawnIds: withdrawnSyndromeIds,
      markedBySyndromeId: markedBySyndromeId,
    );
    final displayed = cards.length;
    final total = diagnosis.syndromes.length;
    final rejected = total - displayed - withdrawnSyndromeIds.length;

    final floorCopy = await _recordFloorBreachIfNeeded(
      sessionId: sessionId,
      messageId: messageId,
      displayed: displayed,
      total: total,
      withdrawn: withdrawnSyndromeIds.length,
      rejected: rejected,
    );

    final emptyCopy = reviewWithdrawnEmptyCopy(
      displayed: displayed,
      total: total,
      withdrawn: withdrawnSyndromeIds.length,
    );

    return CrossPieceReviewGateResult(
      withdrawnSyndromeIds: withdrawnSyndromeIds,
      total: total,
      kept: outcome.kept,
      withdrawn: withdrawnSyndromeIds.length,
      unjudged: outcome.unjudged,
      displayedCount: displayed,
      summary: outcome.summary,
      withdrawnIds: withdrawnReviewIds,
      emptyStateCopy: emptyCopy,
      floorCopy: floorCopy,
    );
  }

  /// 地板事件记录 + 地板文案（R-019 拆出；未破地板 ⇒ null）。
  Future<String?> _recordFloorBreachIfNeeded({
    required String sessionId,
    required String messageId,
    required int displayed,
    required int total,
    required int withdrawn,
    required int rejected,
  }) async {
    final breached = total > 0 && displayed < kObservationFloor;
    if (!breached) return null;
    await _recordFloorBreach(
      sessionId: sessionId,
      messageId: messageId,
      displayed: displayed,
      total: total,
      withdrawn: withdrawn,
      rejected: rejected,
    );
    return observationFloorCopy(displayed);
  }

  void _buildItems(
    List<Syndrome> syndromes,
    List<ReviewItem> items,
    Map<String, String> idToSyndromeId,
    String? chapterText,
    MarkedSyndromeMap? markedBySyndromeId,
  ) {
    // G-08：装配复核输入前先滤未核引文（与展示侧 syndrome_cards 同口径）。
    // 条目不删，只把未逐字落在本章正文里的引文从 evidence 列表剔除。
    // 已测症候改吃落库标记：复核输入只留已核引文（未核不进复核输入）；
    // 未测 / 旧行回退现状实时本章正文闸。
    final gate = chapterText?.trim().isNotEmpty ?? false;
    for (var i = 0; i < syndromes.length; i++) {
      final s = syndromes[i];
      final itemId = '${s.syndromeId}#${i + 1}';
      final marked = markedBySyndromeId?[s.syndromeId];
      final tested = marked != null && isVerified(marked) != null;
      final List<String> backed;
      if (tested) {
        final unverified = unverifiedQuotesOf(marked);
        backed = s.evidence.where((q) => !unverified.contains(q)).toList();
      } else {
        backed = gate
            ? backedEvidenceOnly(s.evidence, chapterText!)
            : s.evidence;
      }
      items.add(
        ReviewItem(
          id: itemId,
          phenomenon: s.explanation,
          // Syndrome 无维度名字段：留空串，prompt 不写「维度=」，不拿严重度冒充维度。
          dimensionName: '',
          evidence: backed,
          severity: s.severity.value,
        ),
      );
      idToSyndromeId[itemId] = s.syndromeId;
    }
  }

  /// 发一次复核请求；异常 / 超时 / 空返回 / 解析不出 ⇒ 全部 unjudged。
  Future<CrossPieceReviewOutcome> _reviewOnce({
    required String user,
    required List<String> expectedIds,
  }) async {
    try {
      final raw = await _llmClient.chatCompletion([
        ChatMessage(role: 'system', content: kCrossPieceReviewSystem),
        ChatMessage(role: 'user', content: user),
      ], maxTokens: kCrossPieceReviewMaxTokens);
      return parseCrossPieceReview(raw, expectedIds: expectedIds);
    } catch (_) {
      // 失败不撤任何一条：全部 unjudged，展示不变。
      return parseCrossPieceReview('', expectedIds: expectedIds);
    }
  }

  /// 零调用结果：不发请求、不写 KV；地板闸仍按实际上屏条数判。
  CrossPieceReviewGateResult _skipResult({
    required ParsedDiagnosis diagnosis,
    String? chapterText,
    MarkedSyndromeMap? markedBySyndromeId,
  }) {
    final cards = syndromeCardsForDisplay(
      diagnosis,
      chapterText: chapterText,
      markedBySyndromeId: markedBySyndromeId,
    );
    final total = diagnosis.syndromes.length;
    final floorBreached = total > 0 && cards.length < kObservationFloor;
    return CrossPieceReviewGateResult(
      withdrawnSyndromeIds: const [],
      total: total,
      kept: 0,
      withdrawn: 0,
      unjudged: 0,
      displayedCount: cards.length,
      summary: 'xreview n=$total kept=0 withdrawn=0 unjudged=0',
      floorCopy: floorBreached ? observationFloorCopy(cards.length) : null,
    );
  }

  /// 复核计数 + 撤回 id 落 KV（只写计数与 id；落库行 / 审计面不动）。
  Future<void> _persistKv({
    required String messageId,
    required int total,
    required CrossPieceReviewOutcome outcome,
    required List<String> withdrawnReviewIds,
  }) async {
    final value = jsonEncode({
      'n': total,
      'kept': outcome.kept,
      'withdrawn': outcome.withdrawn,
      'unjudged': outcome.unjudged,
      'withdrawnIds': withdrawnReviewIds,
    });
    await _appStateRepo?.setValue('$kXreviewKeyPrefix$messageId', value);
  }

  /// 地板 Breach：写 error_logs 事件 + 下沉回调。事件体只带计数与标识，不写正文。
  Future<void> _recordFloorBreach({
    required String sessionId,
    required String messageId,
    required int displayed,
    required int total,
    required int withdrawn,
    required int rejected,
  }) async {
    final context = <String, Object?>{
      'event': kFloorBreachEvent,
      'displayed': displayed,
      'total': total,
      'withdrawn': withdrawn,
      'rejected': rejected,
      'sessionId': sessionId,
      'messageId': messageId,
    };
    _eventSink?.call(kFloorBreachEvent, context);
    await _errorLogRepo?.insertErrorLog(
      level: 'warn',
      category: 'general',
      message: 'observation floor breach: displayed=$displayed total=$total',
      context: context,
    );
  }
}
