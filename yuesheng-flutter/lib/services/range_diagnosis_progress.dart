// ─────────────────────────────────────────────────────────────
// range_diagnosis_progress — 范围诊断的「进度流」层
//
// `RangeDiagnosisRunner` 只会循环 + 推进 run，它不知道卡面要什么；
// `buildRangeDiagnosisSummary` 只会算一次，它不知道什么时候该算。
// 本文件把两件事接起来：每完成一章 ⇒ 重新读库算累加 ⇒ 推一次 [RangeDiagnosisProgress]，
// 卡面只订阅这一个回调，不再自己拼进度、不再自己排问题。
//
// 分期评价（舰长 2026-12-27）的尾句也放这里：[rangeEarlyNote]。
// 「看到第几章」必须由 run 推出来，**不许写死**——上一批的病根之一就是写死「前两章」。
// ─────────────────────────────────────────────────────────────

import '../data/database/database.dart';
import 'diagnosis_run.dart';
import 'range_diagnosis_runner.dart';
import 'range_diagnosis_summary.dart';

/// 一次进度快照：跑到哪了 + 已经累加出什么。
class RangeDiagnosisProgress {
  final DiagnosisRun run;
  final RangeDiagnosisSummary? summary;

  /// 本轮正文总字数低于短章阈值（[kScopeMinWords]）：判词只作参考。
  final bool shortContent;

  const RangeDiagnosisProgress({
    required this.run,
    this.summary,
    this.shortContent = false,
  });

  /// 进度句只认 run（与 `DiagnosisRun.progressLabel` 同源）。
  String get progressLabel => run.progressLabel;

  /// 还在跑 ⇒ 可以出早评；跑完 ⇒ 出总评，早评让位。
  bool get isRunning =>
      run.status == DiagnosisRunStatus.running && !run.isComplete;

  /// 早评尾句；没有「后面还在看」的语义时返回 null（不硬凑一句）。
  String? get earlyNote => rangeEarlyNote(run);

  /// 短章提示：正文偏短时明示「判词只作参考」；非短章不出这句。
  String? get shortNote => shortContent ? '正文偏短，下面的判词只作参考，不代表这本书没问题。' : null;
}

/// 「这是我目前看到第 1–3 章的结论，后面的内容还在看，后面会一起汇总发给你。」
///
/// 只在「已跑了一部分、还有没跑的」时说；跑完或一章没跑都不说。
/// 章号由 run 的连续区间 + 已完成数推出（run 内章序即阅读序）。
String? rangeEarlyNote(DiagnosisRun run) {
  // 已停/已失败/已跑完都不说「还在看」——那是把没做的事说成在做。
  if (run.status != DiagnosisRunStatus.running) return null;
  final seen = run.doneCount;
  if (seen == 0 || run.pendingChapterIds.isEmpty) return null;
  final lastSeen = run.fromNo + seen - 1;
  final range = seen == 1 ? '第 $lastSeen 章' : '第 ${run.fromNo}–$lastSeen 章';
  return '这是我目前看到$range的结论，后面的内容还在看，后面会一起汇总发给你。';
}

/// 中途停 / 失败时的告知句；完成或还在跑返回 null（不出这句）。
///
/// 两种终止分开说：失败（paused）= 断在哪一章；用户停（cancelled）= 主动停。
String? stoppedNoteOf(DiagnosisRun run) {
  if (run.status != DiagnosisRunStatus.paused &&
      run.status != DiagnosisRunStatus.cancelled) {
    return null;
  }
  final pending = run.pendingChapterIds;
  if (pending.isEmpty) return null;
  final nextNo = run.fromNo + run.chapterIds.indexOf(pending.first);
  if (run.status == DiagnosisRunStatus.paused) {
    return '第 $nextNo 章没跑完就中断了，还剩 ${pending.length} 章没看；'
        '再说一次「诊断」会从这一章接着跑。';
  }
  return '你停在这里，还剩 ${pending.length} 章没看；'
      '再说一次「诊断」会接着跑没完成的章。';
}

/// 编排：runner 循环 + 每次落库后重算累加 + 推进度。
///
/// `diagnoseChapter` 是注入的单章诊断动作（接线后来自真实诊断服务，
/// 测试里是假实现）；失败/停用的语义一律沿用 runner，不在这里另立一套。
class RangeDiagnosisCoordinator {
  final AppDatabase db;
  final DiagnosisRunStore store;
  final ChapterDiagnoser diagnoseChapter;
  final bool shortContent;

  RangeDiagnosisCoordinator({
    required this.db,
    required this.store,
    required this.diagnoseChapter,
    this.shortContent = false,
  });

  Future<RangeRunOutcome> run(
    DiagnosisRun run, {
    bool Function()? shouldStop,
    void Function(RangeDiagnosisProgress)? onProgress,
  }) async {
    Future<void> emit(DiagnosisRun current) async {
      final summary = await buildRangeDiagnosisSummary(db: db, run: current);
      onProgress?.call(
        RangeDiagnosisProgress(
          run: current,
          summary: summary,
          shortContent: shortContent,
        ),
      );
    }

    final runner = RangeDiagnosisRunner(
      store: store,
      diagnoseChapter: diagnoseChapter,
    );
    final outcome = await runner.run(
      run,
      shouldStop: shouldStop,
      onProgress: emit,
    );
    // 收尾再推一次：卡面靠这一次把「跑完/失败/停」落到总评上。
    await emit(outcome.run);
    return outcome;
  }
}
