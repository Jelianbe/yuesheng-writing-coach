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

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../services/diagnosis_run.dart';
import '../services/range_diagnosis_progress.dart';
import '../services/range_diagnosis_summary.dart';
import '../theme/app_typography.dart';
import '../types/teaching_types.dart';

/// 卡体 Key（接线后真机断言用）。
const Key kDiagnosisRangeCardKey = Key('diagnosis-range-card');

/// 卡片最多列几条问题：多了会把卡撑成一屏，剩下的用「另有 N 个」收口。
const int kRangeCardMaxRows = 5;

/// 累加卡。
class DiagnosisRangeCard extends StatelessWidget {
  final RangeDiagnosisProgress progress;
  final VoidCallback? onStop;
  final VoidCallback? onOpenDetail;

  const DiagnosisRangeCard({
    super.key,
    required this.progress,
    this.onStop,
    this.onOpenDetail,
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
            ? '已停在 第 ${_lastSeenNo(run)} 章 · ${run.rangeLabel}'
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
    final shown = rows.take(kRangeCardMaxRows).toList();
    final rest = rows.length - shown.length;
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
    final stopped =
        run.status == DiagnosisRunStatus.paused ||
        run.status == DiagnosisRunStatus.cancelled;
    if (!stopped) return const [];
    final remaining = run.pendingChapterIds.length;
    if (remaining == 0) return const [];
    return [
      const SizedBox(height: AppSpacing.sm),
      Text('已停在这里，后面 $remaining 章还没跑。', style: t.caption),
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
