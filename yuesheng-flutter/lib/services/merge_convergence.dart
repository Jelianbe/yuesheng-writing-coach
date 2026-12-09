// ─────────────────────────────────────────────────────────────
// merge_convergence — 长文合并机械收敛层（W-15-A，验收④）
//
// 设计稿：docs/designs/2026-10-15-W15-超上下文策略与合并收敛-设计稿v2.md §3.4
//
// 动因：merge prompt 的「数量原则（超过 5 条保留前 5）」是**纯 prompt 软约束**，
// 模型可违约（同章实测 25/16/25/19 条，_kMergeRelevanceGate 注释取证）。
// 本层把「去重 + 排序 + 条数上限」变为**代码侧机械执行**。
//
// 边界（ADR-C67 全量落库裁决不受影响）：
//   - 收敛只作用于**卡片展示集合**（诊断结果卡显示前 5 条）；
//   - 落库集合 = diagnosis.syndromes 全量，本层不参与 commit 链路；
//   - `syndromeCount` 仍报全量条数（用户可见「共诊断 N 条，卡片详列前 5」）；
//   - 溢出条目不丢弃：[ConvergenceReport.overflow] 携带全量，供后续
//     W-15-B 接「feedback_summary 概括」与日志。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';

import '../types/teaching_types.dart';
import 'merge_convergence_steps.dart';
export 'merge_convergence_steps.dart'
    show evidenceJaccard, kEvidenceJaccardThreshold;

/// 收敛执行报告（入日志/快照，W-15-B 接快照落库）。
class ConvergenceReport {
  /// 收敛前条数（= diagnosis.syndromes.length，全量）
  final int rawCount;

  /// 去重后条数（同 id + 证据交并比 ≥ 阈值者合并）
  final int dedupedCount;

  /// 展示条数（≤ kMergeDisplayCap）
  final int displayedCount;

  /// 溢出条目（排序在 [kMergeDisplayCap] 之后，未上卡，未丢弃）
  final List<Syndrome> overflow;

  const ConvergenceReport({
    required this.rawCount,
    required this.dedupedCount,
    required this.displayedCount,
    required this.overflow,
  });
}

/// 展示收敛上限（与 merge prompt「数量原则」的 5 条同口径）。
const int kMergeDisplayCap = 5;

/// 机械收敛：去重 → 排序（复用 W-19-A 展示排序）→ 截前 [kMergeDisplayCap] 条。
///
/// 纯函数：不改输入列表。返回（展示条目, 报告）。
({List<Syndrome> displayed, ConvergenceReport report}) mergeOutputConvergence(
  List<Syndrome> syndromes,
) {
  final deduped = dedupByEvidence(syndromes);
  final sorted = sortCardOrder(deduped);

  // 3. 截前 kMergeDisplayCap 条（溢出不丢弃，进报告）
  final displayed = sorted.take(kMergeDisplayCap).toList();
  final overflow = sorted.skip(kMergeDisplayCap).toList();

  final report = ConvergenceReport(
    rawCount: syndromes.length,
    dedupedCount: deduped.length,
    displayedCount: displayed.length,
    overflow: overflow,
  );
  debugPrint(
    '[W-15-A] merge 收敛: raw=${report.rawCount} deduped=${report.dedupedCount} '
    'displayed=${report.displayedCount} overflow=${report.overflow.length}',
  );
  return (displayed: displayed, report: report);
}
