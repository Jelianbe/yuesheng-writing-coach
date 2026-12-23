// ─────────────────────────────────────────────────────────────
// merge_convergence_steps — 症候去重 / 排序 / 合并步（R-019 职责级外提）
//
// 机械收敛的步函数：证据归一化 + Jaccard、同 id 高重叠合并、pending 条目
// 尾部排序。父文件 merge_convergence.dart 只保留报告类型、展示上限与
// 编排器 mergeOutputConvergence。
//
// 无反向依赖：本库不 import 父文件；evidenceJaccard / kEvidenceJaccardThreshold
// 作为既有对外 API 由父文件回导，供 diagnosis_integration_service 继续经
// merge_convergence.dart 取到。
// ─────────────────────────────────────────────────────────────

import '../types/teaching_types.dart';
import 'cooccurrence_adjudication_data.dart';
import 'intervention_value.dart';

/// 证据交并比阈值（设计稿 §3.4 待批项 ②，舰长批量批稿时一并放行）。
const double kEvidenceJaccardThreshold = 0.5;

/// 归一化单条证据（去空白 + 小写，用于集合比对）。
Set<String> _normalizedEvidence(List<String> evidence) => evidence
    .map((e) => e.replaceAll(RegExp(r'\s+'), '').toLowerCase())
    .where((e) => e.isNotEmpty)
    .toSet();

/// 两条症候的证据交并比（Jaccard；任一方为空集 → 0，不合并）。
double evidenceJaccard(List<String> a, List<String> b) {
  final sa = _normalizedEvidence(a);
  final sb = _normalizedEvidence(b);
  if (sa.isEmpty || sb.isEmpty) return 0;
  final inter = sa.intersection(sb).length;
  final union = sa.union(sb).length;
  return union == 0 ? 0 : inter / union;
}

/// 同 id 高重叠合并：severity 取最高，evidence 取并集，name/explanation
/// 取先出现者（首个非空）；pending_context 取「任一标记即保留」（W-15-B：
/// 缺口标记是保守信号，合并不应抹掉——两份中任一份自标了跨块因果依赖，
/// 合并后的条目仍须带「暂时无法判断」徽标排尾部）。
Syndrome _mergeTwo(Syndrome keep, Syndrome other) {
  return Syndrome(
    syndromeId: keep.syndromeId,
    name: keep.name,
    severity: keep.severity.index >= other.severity.index
        ? keep.severity
        : other.severity,
    evidence: {...keep.evidence, ...other.evidence}.toList(),
    explanation: keep.explanation,
    readerImpact: keep.readerImpact ?? other.readerImpact,
    interventionValue: _higherValue(
      keep.interventionValue,
      other.interventionValue,
    ),
    pendingContext: keep.pendingContext ?? other.pendingContext,
  );
}

String? _higherValue(String? a, String? b) =>
    interventionValueRank(a) >= interventionValueRank(b) ? a : b;

/// 去重：按 syndromeId 分组，组内贪心合并（证据重叠 ≥ 阈值）。
List<Syndrome> dedupByEvidence(List<Syndrome> syndromes) {
  final byId = <String, List<Syndrome>>{};
  for (final s in syndromes) {
    byId.putIfAbsent(s.syndromeId, () => []).add(s);
  }
  final deduped = <Syndrome>[];
  for (final group in byId.values) {
    final kept = <Syndrome>[];
    for (final s in group) {
      final twin = kept.indexWhere(
        (k) =>
            evidenceJaccard(k.evidence, s.evidence) >=
            kEvidenceJaccardThreshold,
      );
      if (twin >= 0) {
        kept[twin] = _mergeTwo(kept[twin], s);
      } else {
        kept.add(s);
      }
    }
    deduped.addAll(kept);
  }
  return deduped;
}

/// 排序：pending_context=true 条目**不参与严重度主序**（W-15-B 验收③：
/// 跨块因果缺口——结论「暂时无法判断」，单独排尾部，不挤占可判断条目
/// 的展示位）；其余复用 W-19-A 展示排序（severity 主序 + 同档内干预价值）
/// 后，pending 条目按原相对顺序追加在尾部。
List<Syndrome> sortCardOrder(List<Syndrome> deduped) {
  final normal = sortSyndromesForDiagnosisCard(
    deduped.where((s) => s.pendingContext != true).toList(),
  );
  final pending = deduped.where((s) => s.pendingContext == true).toList();
  return [...normal, ...pending];
}

/// D′ 共现裁决硬兜底（§4.1 方案③，只做「主从」）。
///
/// 对 `status == active && kind == primarySecondary` 的裁决对：两条同现
/// 且证据 Jaccard ≥ [kEvidenceJaccardThreshold]（0.5）⇒ 保留主条、从条
/// 证据并入主条 `evidence` 后丢弃从条（合并做法同 [_mergeTwo]）；
/// **互斥对一律不硬裁**；证据不达阈值的主从对各出各的（防误砍，§4.2 G3）。
///
/// 纯函数：不改输入列表；返回保留集合与被裁决掉的从条 ID 清单
/// （供日志/回执/审计，G3 读数）。
({List<Syndrome> syndromes, List<String> adjudicated}) adjudicateCooccurrence(
  List<Syndrome> syndromes,
) {
  final byId = {for (final s in syndromes) s.syndromeId: s};
  final kept = [...syndromes];
  final adjudicated = <String>[];

  for (final rule in kCooccurrenceRules) {
    if (rule.status != CooccurrenceStatus.active ||
        rule.kind != CooccurrenceKind.primarySecondary) {
      continue;
    }
    final primary = byId[rule.a];
    final secondary = byId[rule.b];
    if (primary == null || secondary == null) continue;
    if (evidenceJaccard(primary.evidence, secondary.evidence) <
        kEvidenceJaccardThreshold) {
      continue;
    }
    final merged = _mergeTwo(primary, secondary);
    kept.removeWhere((s) => s.syndromeId == rule.b);
    final idx = kept.indexWhere((s) => s.syndromeId == rule.a);
    if (idx >= 0) kept[idx] = merged;
    byId[rule.a] = merged;
    adjudicated.add(rule.b);
  }
  return (syndromes: kept, adjudicated: adjudicated);
}
