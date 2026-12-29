// ─────────────────────────────────────────────────────────────
// diagnosis_range_card — 范围诊断的累加卡（一张卡，边跑边长）
//
// 舰长 2026-12-27 定的形态（原话要点）：评价和诊断卡同时出现；卡挂一个诊断进度；
// 证据部分带章节索引；随着诊断进行，严重程度、出现频率叠加；全部完成后再额外出
// 一版全局总计 —— 不是另开一张卡，是同一张卡把「进行中」换挡成「已完成」。
//
// 三条不许越界的口径（都写成代码）：
//   1. **进度只认 run**：`progress` 传进来是什么就是什么，卡面不自己数章；
//   2. **分母不足不出跨章判词**：`summary.canSpeakCrossChapter == false` 时不给
//      「反复 / 系统性」类措辞，只列本章内问题；
//   3. **早评与总评互斥**：还在跑 ⇒ 出 `earlyNote`；跑完 ⇒ 出总评抬头，不说「还在看」。
//
// 这一批只画卡，不接线（chat 页那层要等单章诊断抽取完）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../providers/range_diagnosis_providers.dart';
import '../providers/session_providers.dart';
import '../services/diagnosis_run.dart';
import '../services/range_diagnosis_progress.dart';
import '../services/range_diagnosis_summary.dart';
import '../theme/app_typography.dart';
import '../types/teaching_types.dart';
import 'yue_sheet.dart' show showYueModalBottomSheet;

/// 卡体 Key（接线后真机断言用）。
const Key kDiagnosisRangeCardKey = Key('diagnosis-range-card');

/// 卡片最多列几条问题：多了会把卡撑成一屏，剩下的用「另有 N 个」收口。
const int kRangeCardMaxRows = 5;

/// 累加卡。
class DiagnosisRangeCard extends StatelessWidget {
  final RangeDiagnosisProgress progress;
  final VoidCallback? onStop;
  final VoidCallback? onOpenDetail;

  /// 详情弹窗内传 true：列全部问题（不受 [kRangeCardMaxRows] 截断）。
  final bool expandAll;

  const DiagnosisRangeCard({
    super.key,
    required this.progress,
    this.onStop,
    this.onOpenDetail,
    this.expandAll = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.text;
    final run = progress.run;
    final summary = progress.summary;
    return Container(
      key: kDiagnosisRangeCardKey,
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: p.surfaceWhite,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: p.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _head(context, run),
          const SizedBox(height: AppSpacing.sm),
          _bar(context, run),
          const SizedBox(height: AppSpacing.md),
          ..._body(t, summary, run),
          if (progress.isRunning && onStop != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onStop,
                child: Text('先停在这里', style: t.caption),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 抬头：跑着说「正在逐章看」，跑完说「范围内看完了」；中途停/失败必须如实
  /// 说停在哪一章，不许继续挂「正在逐章诊断」。
  Widget _head(BuildContext context, DiagnosisRun run) {
    final t = context.text;
    String title;
    switch (run.status) {
      case DiagnosisRunStatus.completed:
        title = '范围诊断完成 · ${run.rangeLabel}';
      case DiagnosisRunStatus.running:
        title = '正在逐章诊断 · ${run.rangeLabel}';
      case DiagnosisRunStatus.paused:
        title = run.doneCount > 0
            ? '诊断中断 · 已看完 第 ${_lastSeenNo(run)} 章 · ${run.rangeLabel}'
            : '诊断未能继续 · ${run.rangeLabel}';
      case DiagnosisRunStatus.cancelled:
        title = run.doneCount > 0
            ? '已停在 第 ${_lastSeenNo(run)} 章 · ${run.rangeLabel}'
            : '已取消 · ${run.rangeLabel}';
    }
    return Row(
      children: [
        Expanded(child: Text(title, style: t.title)),
        Text(run.progressLabel, style: t.caption),
      ],
    );
  }

  /// 最后已跑完的章号（阅读序）；doneCount=0 时无意义，调用方先判 doneCount。
  int _lastSeenNo(DiagnosisRun run) => run.fromNo + run.doneCount - 1;

  /// 进度条：只读 run，卡面不另算。
  Widget _bar(BuildContext context, DiagnosisRun run) {
    final p = context.palette;
    final total = run.totalChapters;
    final value = total == 0 ? 0.0 : run.doneCount / total;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 4,
        backgroundColor: p.primarySoft,
        valueColor: AlwaysStoppedAnimation<Color>(p.primary),
      ),
    );
  }

  List<Widget> _body(
    AppTypography t,
    RangeDiagnosisSummary? summary,
    DiagnosisRun run,
  ) {
    final rows = summary?.rows ?? const <RangeSyndromeRow>[];
    final diagnosed = summary?.diagnosedChapters ?? 0;
    if (rows.isEmpty) {
      // 0 章落下判词时不许说「没检出问题」——那可能是这一轮根本没跑成，
      // 不是这本书没问题；只有真读过章却没报问题时才保留原句。
      final emptyText = diagnosed == 0
          ? (progress.isRunning
                ? '这一章还没看出问题，继续往下看。'
                : '这一轮没有落下判词（0 章有结果），不是这本书没问题。')
          : (progress.isRunning ? '这一章还没看出问题，继续往下看。' : '这个范围里没检出问题。');
      return [
        Text(emptyText, style: t.caption),
        ..._shortNote(t),
        ..._stoppedNote(t, run),
        if (progress.earlyNote != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(progress.earlyNote!, style: t.caption),
        ],
      ];
    }
    final shown = expandAll ? rows : rows.take(kRangeCardMaxRows).toList();
    final rest = expandAll ? 0 : rows.length - shown.length;
    return [
      for (final row in shown) _row(t, row, summary!.diagnosedChapters),
      if (rest > 0)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.xs),
          child: Text('另有 $rest 个问题，展开看全部', style: t.caption),
        ),
      ..._shortNote(t),
      ..._stoppedNote(t, run),
      if (progress.earlyNote != null) ...[
        const SizedBox(height: AppSpacing.sm),
        Text(progress.earlyNote!, style: t.caption),
      ],
    ];
  }

  /// 短章提示：正文偏短时挂一句「判词只作参考」，非短章不出。
  List<Widget> _shortNote(AppTypography t) {
    final note = progress.shortNote;
    if (note == null) return const [];
    return [
      const SizedBox(height: AppSpacing.sm),
      Text(note, style: t.caption),
    ];
  }

  /// 中途停/失败：如实写还剩几章没跑；running/completed 不出这句。
  List<Widget> _stoppedNote(AppTypography t, DiagnosisRun run) {
    final note = stoppedNoteOf(run);
    if (note == null) return const [];
    return [
      const SizedBox(height: AppSpacing.sm),
      Text(note, style: t.caption),
    ];
  }

  /// 一条问题：严重度徽标 + 名 + 出现章号（带分母）+ 首次出现那句原文。
  Widget _row(AppTypography t, RangeSyndromeRow row, int diagnosed) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _badge(row.severity),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(row.name, style: t.body)),
              Text(row.chaptersLabel, style: t.caption),
            ],
          ),
          if (row.firstEvidence.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.lg, top: 2),
              child: Text('「${row.firstEvidence}」', style: t.caption),
            ),
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.lg, top: 2),
            child: Text(row.describe(diagnosed), style: t.caption),
          ),
        ],
      ),
    );
  }

  Widget _badge(Severity s) {
    final (bg, fg) = switch (s) {
      Severity.l3 => (const Color(0xFFFBE3E1), const Color(0xFF9C2B22)),
      Severity.l2 => (const Color(0xFFFDF0DC), const Color(0xFF8A5A12)),
      Severity.l1 => (const Color(0xFFE7F0E6), const Color(0xFF35603A)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppSpacing.xs),
      ),
      child: Text(
        s.value,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}

/// 跑批前结局的告知卡（空书 / 选范围后放弃）：不建 run，只挂一句实话。
class DiagnosisRangeNoticeCard extends StatelessWidget {
  final String message;

  const DiagnosisRangeNoticeCard({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.text;
    return Container(
      key: const Key('diagnosis-range-notice'),
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: p.surfaceWhite,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: p.borderSoft),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: p.textSecondary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(message, style: t.caption)),
        ],
      ),
    );
  }
}

/// 范围诊断底部紧凑横条（挂在输入框上方，绝不占满屏幕）：
/// 只显示状态 + 进度，问题明细全部收进「详情」小弹窗；可关、发新消息自动收起。
class RangeDiagnosisDock extends ConsumerWidget {
  const RangeDiagnosisDock({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionBootstrapProvider).valueOrNull?.sessionId;
    final progress = ref.watch(rangeDiagnosisProgressProvider);
    if (progress != null &&
        (session == null || progress.run.sessionId == session)) {
      return const _RangeDockBar();
    }
    final notice = ref.watch(rangeDiagnosisNoticeProvider);
    if (notice != null && (session == null || notice.sessionId == session)) {
      return _RangeNoticeBar(message: notice.message);
    }
    return const SizedBox.shrink();
  }
}

class _RangeNoticeBar extends ConsumerWidget {
  final String message;
  const _RangeNoticeBar({required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      key: const Key('range-diagnosis-notice-dock'),
      margin: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: context.palette.surfaceWhite,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: context.palette.borderSoft),
      ),
      child: Row(
        children: [
          Expanded(child: Text(message, style: context.text.caption)),
          IconButton(
            key: const Key('range-notice-close'),
            tooltip: '关闭提示',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () =>
                ref.read(rangeDiagnosisNoticeProvider.notifier).state = null,
          ),
        ],
      ),
    );
  }
}

class _RangeDockBar extends ConsumerWidget {
  const _RangeDockBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(rangeDiagnosisProgressProvider);
    if (progress == null) return const SizedBox.shrink();
    final p = context.palette;
    return Container(
      key: const Key('range-diagnosis-dock'),
      margin: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: p.surfaceWhite,
        borderRadius: BorderRadius.circular(AppSpacing.md),
        border: Border.all(color: p.borderSoft),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _actions(context, ref, progress),
          if (progress.isRunning) _bar(progress.run),
        ],
      ),
    );
  }

  Widget _actions(
    BuildContext context,
    WidgetRef ref,
    RangeDiagnosisProgress progress,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            _shortTitle(progress.run),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.text.caption,
          ),
        ),
        TextButton(
          key: const Key('range-dock-detail'),
          onPressed: () => _openDetail(context, progress),
          child: const Text('详情'),
        ),
        if (progress.isRunning)
          TextButton(
            key: const Key('range-dock-stop'),
            onPressed: () =>
                ref.read(rangeDiagnosisStopProvider.notifier).state = true,
            child: const Text('先停'),
          )
        else
          IconButton(
            key: const Key('range-dock-close'),
            tooltip: '收起',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () =>
                ref.read(rangeDiagnosisProgressProvider.notifier).state = null,
          ),
      ],
    );
  }

  Widget _bar(DiagnosisRun run) => LinearProgressIndicator(
    value: run.totalChapters == 0 ? 0.0 : run.doneCount / run.totalChapters,
    minHeight: 2,
  );

  String _shortTitle(DiagnosisRun run) {
    switch (run.status) {
      case DiagnosisRunStatus.running:
        return '正在逐章诊断 · ${run.rangeLabel}（${run.progressLabel}）';
      case DiagnosisRunStatus.completed:
        return '范围诊断完成 · ${run.rangeLabel}（结果已在上方对话）';
      case DiagnosisRunStatus.paused:
        return '诊断中断 · ${run.rangeLabel}（${run.progressLabel}）';
      case DiagnosisRunStatus.cancelled:
        return '已停在这里 · ${run.rangeLabel}（${run.progressLabel}）';
    }
  }

  Future<void> _openDetail(
    BuildContext context,
    RangeDiagnosisProgress initial,
  ) => showYueModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _RangeDetailSheet(initial: initial),
  );
}

/// 「详情」底部小弹窗：内部滚动看全部问题，关闭后回到正常对话消息流。
class _RangeDetailSheet extends ConsumerWidget {
  final RangeDiagnosisProgress initial;
  const _RangeDetailSheet({required this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = MediaQuery.sizeOf(context).height * 0.68;
    final live = ref.watch(rangeDiagnosisProgressProvider) ?? initial;
    return SizedBox(
      height: h,
      child: Column(
        children: [
          _header(context, live),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              child: DiagnosisRangeCard(
                key: const Key('diagnosis-range-detail-sheet-card'),
                progress: live,
                expandAll: true,
                onStop: live.isRunning
                    ? () =>
                          ref.read(rangeDiagnosisStopProvider.notifier).state =
                              true
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, RangeDiagnosisProgress live) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
    child: Row(
      children: [
        Expanded(
          child: Text(
            '诊断详情 · ${live.run.rangeLabel}',
            style: context.text.title,
          ),
        ),
        IconButton(
          tooltip: '关闭详情',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}
