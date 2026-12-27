// ─────────────────────────────────────────────────────────────
// range_diagnosis_runner — 范围诊断的编排器（逐章跑，不碰 UI）
//
// 现有单章诊断焊死在 `chat_diagnosis_controller._runDiagnosis` 里（绑 chat 页
// 状态），不能被循环调用。本文件把「循环」这一层单独拿出来：诊断一章的动作
// 由外部注入（[ChapterDiagnoser]），runner 只负责
//   按顺序跑 → 每章落进度 → 失败暂停（已做的保留）→ 用户可停。
//
// 三条口径（舰长 2026-12-27）：
//   · 中途停/失败，**已诊断的章不丢**，run 状态标 paused/cancelled 而不是清空；
//   · 重入只补没跑的章（[DiagnosisRun.pendingChapterIds]），不重跑花过的钱；
//   · 进度只在 runner 里推进一次，卡面读数取 run.progressLabel，别在别处再算。
// ─────────────────────────────────────────────────────────────

import 'diagnosis_run.dart';

/// 诊断一章的动作（真实实现接单章诊断服务；测试接假实现）。
typedef ChapterDiagnoser = Future<void> Function(String chapterId);

/// 一轮范围诊断的结果。
enum RangeRunOutcomeKind { completed, cancelled, failed }

class RangeRunOutcome {
  final RangeRunOutcomeKind kind;
  final DiagnosisRun run;
  final Object? error;

  const RangeRunOutcome({required this.kind, required this.run, this.error});

  bool get isCompleted => kind == RangeRunOutcomeKind.completed;
}

class RangeDiagnosisRunner {
  final DiagnosisRunStore store;
  final ChapterDiagnoser diagnoseChapter;

  RangeDiagnosisRunner({required this.store, required this.diagnoseChapter});

  /// 跑完 [run] 范围内还没跑的章。
  ///
  /// [shouldStop] 每章结束后问一次（用户按停 ⇒ 返回 true）；
  /// [onProgress] 每完成一章回调一次（卡面刷新用）。回调是**异步**的：
  /// 累加卡要重新读库算概要，同步回调里读不了。
  Future<RangeRunOutcome> run(
    DiagnosisRun run, {
    bool Function()? shouldStop,
    Future<void> Function(DiagnosisRun)? onProgress,
  }) async {
    var current = run;
    for (final chapterId in run.pendingChapterIds) {
      if (shouldStop?.call() ?? false) {
        return _finish(
          current,
          RangeRunOutcomeKind.cancelled,
          DiagnosisRunStatus.cancelled,
        );
      }
      try {
        await diagnoseChapter(chapterId);
      } catch (e) {
        return _finish(
          current,
          RangeRunOutcomeKind.failed,
          DiagnosisRunStatus.paused,
          e,
        );
      }
      current = current.markDone(chapterId);
      await store.save(current);
      await onProgress?.call(current);
    }
    return _finish(
      current,
      RangeRunOutcomeKind.completed,
      DiagnosisRunStatus.completed,
    );
  }

  Future<RangeRunOutcome> _finish(
    DiagnosisRun run,
    RangeRunOutcomeKind kind,
    DiagnosisRunStatus status, [
    Object? error,
  ]) async {
    final saved = run.withStatus(status);
    await store.save(saved);
    return RangeRunOutcome(kind: kind, run: saved, error: error);
  }
}
