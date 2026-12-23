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
    show evidenceJaccard, kEvidenceJaccardThreshold, adjudicateCooccurrence;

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

  /// D′ 共现裁决被裁掉的从条 ID 清单（§4.2 G3；互斥对 / 证据不达阈值
  /// 的主从对不在此列）。
  final List<String> adjudicated;

  const ConvergenceReport({
    required this.rawCount,
    required this.dedupedCount,
    required this.displayedCount,
    required this.overflow,
    this.adjudicated = const [],
  });
}

/// 展示收敛上限（与 merge prompt「数量原则」的 5 条同口径）。
const int kMergeDisplayCap = 5;

/// 溢出落点回调（`T-20261210-06` U2 裁：复用 `error_logs` 的 `diagnosis_overflow` 事件名）。
///
/// 为什么用「可注入 sink」而不是把仓储塞进本层：
/// 1. 本层是**纯函数**（`merge_convergence_test` 十例都靠「纯函数、不改输入」这一条），
///    直接持仓储会把它变成有副作用的对象；
/// 2. 唯一调用点 `diagnosis_flow_handler.dart` 是**冻结面**（只读不写），
///    只能由装配侧（`session_providers.dart`）把落库能力注入进来；
/// 3. 未注入时行为与改前**完全一致**（只有 `debugPrint`），既有用例零影响。
typedef DiagnosisOverflowSink = void Function(ConvergenceReport report);

/// 当前注入的溢出落点（默认 null ⇒ 不落库）。
DiagnosisOverflowSink? _overflowSink;

/// 注入 / 清除溢出落点。生产由 `diagnosisFlowHandlerProvider` 装配时注入，
/// 测试用 `setDiagnosisOverflowSink(null)` 复原（进程级全局，**必须**在 tearDown 清）。
void setDiagnosisOverflowSink(DiagnosisOverflowSink? sink) {
  _overflowSink = sink;
}

/// 机械收敛：去重 → 排序（复用 W-19-A 展示排序）→ 截前 [kMergeDisplayCap] 条。
///
/// 纯函数：不改输入列表。返回（展示条目, 报告）。
({List<Syndrome> displayed, ConvergenceReport report}) mergeOutputConvergence(
  List<Syndrome> syndromes,
) {
  final deduped = dedupByEvidence(syndromes);
  // D′ 共现裁决硬兜底：主从对同现且证据重叠 ≥ 0.5 ⇒ 只留主条；
  // 互斥对 / 证据不达阈值者各出各的（不硬裁）。
  final adjudicatedOut = adjudicateCooccurrence(deduped);
  final sorted = sortCardOrder(adjudicatedOut.syndromes);

  // 3. 截前 kMergeDisplayCap 条（溢出不丢弃，进报告）
  final displayed = sorted.take(kMergeDisplayCap).toList();
  final overflow = sorted.skip(kMergeDisplayCap).toList();

  final report = ConvergenceReport(
    rawCount: syndromes.length,
    dedupedCount: deduped.length,
    displayedCount: displayed.length,
    overflow: overflow,
    adjudicated: adjudicatedOut.adjudicated,
  );
  debugPrint(
    '[W-15-A] merge 收敛: raw=${report.rawCount} deduped=${report.dedupedCount} '
    'displayed=${report.displayedCount} overflow=${report.overflow.length}',
  );
  // 截断发生过 ⇒ 交给注入的落点留痕（`T-20261210-06` AC1/AC2）。
  // 只有**真溢出**才调；零溢出不写日志（否则每轮都留一行噪声，读数不可判）。
  // 落点抛错**不阻断收敛**：诊断链路不能因为「日志写不进」而断（fail-open）。
  if (overflow.isNotEmpty) {
    final sink = _overflowSink;
    if (sink != null) {
      try {
        sink(report);
      } catch (e, st) {
        debugPrint('[W-15-A] 溢出落点失败（不阻断收敛）: $e\n$st');
      }
    }
  }
  return (displayed: displayed, report: report);
}
