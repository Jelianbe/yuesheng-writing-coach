// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCard — 诊断摘要卡（批 1 · 裁点 1 乙）
//
// 流内只放一句结论 + 三档计数（可点进详情对应分组）+ 详情入口；
// 症候明细与剧情层观察全部迁入 DiagnosisDetailSheet。无观察数据时不渲染计数行。
//
// T-20261208-06：观察失败分型（格式不合规 / 截断 / 调用失败）出独立文案，
// 与「本轮暂无记录」分开；失败态与无数据态提供「再观察一次」重试入口。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../config/diagnosis_style.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/outline_repository.dart';
import '../../data/repositories/diagnosis_repository.dart';
import '../../data/repositories/editor_observation_repository.dart';
import '../../data/repositories/reference_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/session_providers.dart'
    show llmClientProvider, sessionRepositoryProvider;
import '../../services/diagnosis_observation_retry_service.dart';
import '../../services/payloads/diagnosis_summary_card_payload.dart';
// T-20261219-21：本章练习项区块拆到 `user_goal_block.dart`（R-019 文件级 ≤500 行）；
// export 保持「摘要卡 = 单一导入点」，测试与调用方不必改 import。
export 'user_goal_block.dart';

import 'user_goal_block.dart';
import '../../services/observation_tier.dart';
import '../../theme/app_typography.dart';
import '../diagnosis_detail_sheet.dart';
import '../diagnosis_cross_chapter_notice.dart';
import '../diagnosis_plot_dropped_notice.dart';

/// 详情入口文案（授权常量，逐字不可改）。
const String kSummaryEntry = '查看详情';

/// 重试入口文案（T-20261208-06 卡面批，逐字不可改）。
const String kObservationRetryEntry = '再观察一次';

/// 空态定位 Key（稳定标识，供测试断言；与占位文案分置，文案定稿不动 Key）。
const Key kPlotAbsentKey = Key('plot-observation-absent');
const Key kPlotClearKey = Key('plot-observation-clear');
const Key kPlotNoMarkerKey = Key('plot-observation-no-marker');
const Key kPlotTruncatedKey = Key('plot-observation-truncated');
const Key kPlotErrorKey = Key('plot-observation-error');
const Key kPlotNoSourceKey = Key('plot-observation-no-source');

/// 2026-12-25：观察仍在异步生成（回执 §二十五）。与「暂无」分置 ——
/// 旧版把「还没跑完」显示成「暂无剧情观察记录」，舰长据此判过产品没有剧情层。
const Key kPlotPendingKey = Key('plot-observation-pending');

/// T-20261211-D4：有观察但全部被「可数事实」硬拦挡下时的带条数空态
/// （与详情面板 `kDetailPlotRejectedKey` 同口径，只此一处差异：卡体是摘要行）。
const Key kPlotRejectedKey = Key('plot-observation-rejected');

/// 2026-12-11：有观察但全部被「引文必须逐字落在本章正文里」硬拦挡下时的带条数
/// 空态。与 [kPlotRejectedKey] 并列而不合并 —— 两道闸挡下的原因不同，
/// 合并成一个数就再也说不清「是哪道闸挡的」。
const Key kPlotUnbackedKey = Key('plot-observation-unbacked');
const Key kObservationRetryKey = Key('observation-retry');

/// R-027：分块诊断部分失败提示条 Key（稳定标识，供测试断言；与占位文案分置）。
const Key kFailedChunksNoticeKey = Key('diagnosis-failed-chunks-notice');

class DiagnosisSummaryCard extends ConsumerStatefulWidget {
  final DiagnosisSummaryCardPayload payload;

  /// 摘要卡消息自身 id（dispatcher 按 msg.id 传入）。重试覆盖写回卡片行时用；
  /// 与 [DiagnosisSummaryCardPayload.diagnosisId]（主诊断消息 id，观察/尝试标记对齐键）
  /// 分开，二者不可混用（T-20261209-07）。
  final String? messageId;

  const DiagnosisSummaryCard({
    super.key,
    required this.payload,
    this.messageId,
  });

  /// 便利构造：从 Message.content 的 JSON 解析 payload。
  /// 解析失败兜底返回空卡（不抛、不回退原始 JSON 气泡）。
  static DiagnosisSummaryCard fromMessageContent(
    String content, {
    Key? key,
    String? sessionId,
    String? messageId,
  }) {
    try {
      final payload = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(content) as Map<String, dynamic>,
      );
      return DiagnosisSummaryCard(
        key: key,
        payload: payload,
        messageId: messageId,
      );
    } catch (_) {
      return DiagnosisSummaryCard(
        key: key,
        messageId: messageId,
        payload: DiagnosisSummaryCardPayload(
          conclusion: '',
          keepCount: 0,
          watchCount: 0,
          styleCount: 0,
          diagnosisId: '',
        ),
      );
    }
  }

  @override
  ConsumerState<DiagnosisSummaryCard> createState() =>
      _DiagnosisSummaryCardState();
}

class _DiagnosisSummaryCardState extends ConsumerState<DiagnosisSummaryCard> {
  bool _retrying = false;

  DiagnosisSummaryCardPayload get _payload => widget.payload;

  void _openDetail({String? focusTier}) {
    showDiagnosisDetailSheet(context, payload: _payload, focusTier: focusTier);
  }

  Future<void> _retryObservation() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      final deps = _buildDependencies();
      final service = DiagnosisObservationRetryService(deps);
      final result = await service.retryOnce(
        summaryMessageId: widget.messageId ?? _payload.diagnosisId,
        diagnosisMessageId: _payload.diagnosisId,
        current: _payload,
      );
      if (!result.refreshed) {
        _showSnack('无法取得原文，未重跑');
        return;
      }
      final refreshed = result.payload;
      final sessionId = await _resolveSessionId();
      if (mounted && sessionId != null) {
        final messages = await ref
            .read(sessionRepositoryProvider)
            .listMessages(sessionId);
        ref.read(chatStoreProvider.notifier).setMessages(messages);
      }
      if (mounted && refreshed != null) {
        setState(() => _replacePayload(refreshed));
      }
      if (result.issue != null) {
        _showSnack('本章仍未取得剧情观察');
      }
    } catch (e, st) {
      _showSnack('再观察一次失败，请稍后重试');
      // 留痕：异常不吞（R-028），界面侧只做提示。
      // ignore: avoid_print
      debugPrint('[retry observation] $e\n$st');
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  /// 刷新本地 payload（widget.payload 由父级经消息列表重建；这里先保证
  /// 当前卡片不闪回旧文案）。
  void _replacePayload(DiagnosisSummaryCardPayload next) {
    setState(() => _local = next);
  }

  DiagnosisSummaryCardPayload? _local;

  DiagnosisSummaryCardPayload get _effective => _local ?? _payload;

  Future<String?> _resolveSessionId() async {
    final cardId = widget.messageId;
    final message = cardId != null
        ? await ref.read(sessionRepositoryProvider).getMessage(cardId)
        : null;
    if (message != null) return message.sessionId;
    final diag = await ref
        .read(sessionRepositoryProvider)
        .getMessage(_payload.diagnosisId);
    return diag?.sessionId;
  }

  ObservationRetryDependencies _buildDependencies() {
    final db = ref.read(appDatabaseProvider);
    return ObservationRetryDependencies(
      sessionRepo: ref.read(sessionRepositoryProvider),
      diagnosisRepo: DiagnosisRepository(db),
      observationRepo: EditorObservationRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      outlineRepo: OutlineRepository(db),
      llmClient: ref.read(llmClientProvider),
    );
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final payload = _effective;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: context.palette.surfaceWhite,
        border: Border.fromBorderSide(
          BorderSide(color: context.palette.border),
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (payload.conclusion.isNotEmpty)
            Text(payload.conclusion, style: context.text.title),
          if (payload.reviewNote != null && payload.reviewNote!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Text(payload.reviewNote!, style: context.text.caption),
            ),
          if (payload.failedChunks > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xxs),
              child: Text(
                key: kFailedChunksNoticeKey,
                '本轮有 ${payload.failedChunks} 段内容未解析成功，诊断结果可能不完整。',
                style: context.text.caption,
              ),
            ),
          _buildPlotBlock(context, payload),
          crossChapterNotice(context, payload.crossChapter),
          // T-20261219-21：本章练习项（B 系统推荐 + A 就地勾选）。作用域键口径收在 UserGoalBlock.fromPayload 内。
          UserGoalBlock.fromPayload(payload),
          const SizedBox(height: AppSpacing.sm),
          _buildEntry(context),
        ],
      ),
    );
  }

  Widget _buildPlotBlock(
    BuildContext context,
    DiagnosisSummaryCardPayload payload,
  ) {
    if (payload.observationPendingNow()) return _buildPendingBlock(context);
    if (payload.observationUnavailable) {
      final (placeholder, key) = _unavailableCopy(payload.observationIssue);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.sm),
          Text(key: key, placeholder, style: context.text.caption),
          _buildRetryButton(context),
        ],
      );
    }
    if (!payload.hasObservationData) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.sm),
          _buildEmptyState(
            context,
            key: kPlotAbsentKey,
            placeholder: kPlotObservationAbsentPlaceholder,
          ),
          _buildRetryButton(context),
        ],
      );
    }
    // T-20261211-D4（舰长 2026-12-11 裁）：条目为空时的三种口径，见 [_buildEmptyItemsBlock]。
    if (payload.observations.isEmpty) {
      return _buildEmptyItemsBlock(context, payload);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        _buildCountRow(context, payload),
        plotDroppedNotice(context, payload),
      ],
    );
  }

  /// 剧情观察仍在异步生成：纯等待态，不给「再观察一次」（同 messageId 已有记录会
  /// 被短路，点了也是空转）。回执 §二十五。
  Widget _buildPendingBlock(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: AppSpacing.sm),
      Text(
        kPlotObservationPendingPlaceholder,
        key: kPlotPendingKey,
        style: context.text.caption,
      ),
    ],
  );

  (String, Key) _unavailableCopy(String? issue) {
    switch (issue) {
      case kObservationIssueTruncated:
        return (kPlotObservationTruncatedPlaceholder, kPlotTruncatedKey);
      case kObservationIssueError:
        return (kPlotObservationErrorPlaceholder, kPlotErrorKey);
      case kObservationIssueNoSource:
        return (kPlotObservationNoSourcePlaceholder, kPlotNoSourceKey);
      case kObservationIssueNoMarker:
      default:
        return (kPlotObservationNoMarkerPlaceholder, kPlotNoMarkerKey);
    }
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required Key key,
    required String placeholder,
  }) {
    return Text(key: key, placeholder, style: context.text.caption);
  }

  /// 条目为空时的三种口径（T-20261211-D4 抽出，保持 `_buildPlotBlock` ≤50 行）。
  ///
  /// ① 有被闸挡下的条数（`rejectedObservationCount > 0`）⇒ **必须出带条数文案**：
  ///    此前无条件走「本章剧情暂无明显可留意之处」，等于把「报了但被拦」伪装成
  ///    「没有可留意」—— 属「缺失即伪造」同族。口径与详情面板
  ///    `diagnosis_detail_sheet_parts.dart:167` 一致，不依赖 `observationStatus`
  ///    取值（上游落的是 present + 0 条目 + rejectedCount>0）。
  /// ② status 缺键（unknown）⇒ 读侧不猜：不出任何空态文案（同面板 `unknown`）。
  /// ③ 其余（显式 present/absent 且 0 条、无被拒）⇒ 出「无可留意」原文案。
  Widget _buildEmptyItemsBlock(
    BuildContext context,
    DiagnosisSummaryCardPayload payload,
  ) {
    if (payload.rejectedObservationCount > 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.sm),
          _buildEmptyState(
            context,
            key: kPlotRejectedKey,
            placeholder: '本章 ${payload.rejectedObservationCount} 条观察未通过可数校验',
          ),
        ],
      );
    }
    // 2026-12-11：引文校验挡下的条数。**必须带条数**——静默变空会把「全被挡」读成「本章没问题」。
    if (payload.unbackedObservationCount > 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: AppSpacing.sm),
          _buildEmptyState(
            context,
            key: kPlotUnbackedKey,
            placeholder: '本章 ${payload.unbackedObservationCount} 条观察未通过引文校验',
          ),
        ],
      );
    }
    if (payload.observationStatus == kObservationStatusUnknown) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        _buildEmptyState(
          context,
          key: kPlotClearKey,
          placeholder: kPlotObservationClearPlaceholder,
        ),
      ],
    );
  }

  Widget _buildRetryButton(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        key: kObservationRetryKey,
        onPressed: _retrying ? null : _retryObservation,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          minimumSize: const Size(0, 48),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          _retrying ? '正在观察…' : kObservationRetryEntry,
          style: context.text.subBody.copyWith(color: context.palette.primary),
        ),
      ),
    );
  }

  Widget _buildCountRow(
    BuildContext context,
    DiagnosisSummaryCardPayload payload,
  ) {
    final chips = <_TierChip>[
      _TierChip(label: kTierKeep, count: payload.keepCount, tier: 'keep'),
      _TierChip(label: kTierWatch, count: payload.watchCount, tier: 'watch'),
      _TierChip(label: kTierStyle, count: payload.styleCount, tier: 'style'),
    ];
    return Row(
      children: [
        for (final chip in chips) ...[
          _buildChip(context, chip),
          const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }

  Widget _buildChip(BuildContext context, _TierChip chip) {
    final accent = observationTierAccent(context.palette, chip.tier);
    return Opacity(
      opacity: chip.count == 0 ? kTierMutedAlpha : 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _openDetail(focusTier: chip.tier),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: accent.bg,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: chip.tier == 'style'
                ? Border.all(color: context.palette.borderSoft)
                : null,
          ),
          child: Text(
            '${chip.label} ${chip.count}',
            style: context.text.microCaption.copyWith(
              fontWeight: FontWeight.w600,
              color: accent.accent,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEntry(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: TextButton(
        onPressed: () => _openDetail(),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              kSummaryEntry,
              style: context.text.subBody.copyWith(
                color: context.palette.primary,
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: context.palette.primary),
          ],
        ),
      ),
    );
  }
}

/// 摘要卡计数行的一档（内部值对象，不对外暴露）。
class _TierChip {
  final String label;
  final int count;
  final String tier;

  const _TierChip({
    required this.label,
    required this.count,
    required this.tier,
  });
}
