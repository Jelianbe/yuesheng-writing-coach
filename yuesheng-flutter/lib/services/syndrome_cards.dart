// ─────────────────────────────────────────────────────────────
// syndrome_cards — 卡片展示用症候列表的**映射**（2026-12-11 从
// `diagnosis_flow_handler.dart` 原样迁出，不改任何判据）
//
// 为什么迁出：handler 本轮因「诊断链引文门槛接线」涨到 1885 行，
// 顶破 R-019 文件级容差（基线 1853 + 18 = 1871）。迁出的是**独立职责**——
// 「ParsedDiagnosis → 展示用 payload 行」的纯映射，与「诊断怎么收尾」无关，
// 任何诊断入口都会消费它；不是为凑行数的机械拆分。
//
// W-15-A：机械收敛（去重→排序→截前 5）只作用**卡片展示集合**；
// syndromeCount 保持全量（「共诊断 N 条」），落库集合与顺序不变
// （ADR-C67 全量落库）。溢出条目进 ConvergenceReport（不丢弃）。
//
// 2026-12-11 · 共享判据接线（诊断链「防回退」）：给了 [chapterText] 时，
// 每条 evidence 必须逐字落在本章正文里才进卡片；不中的引文**只在展示集合
// 里被剔除**（症候本身保留，落库集合不动 —— 审计面仍能看到模型原话）。
// 实测本轮诊断链 44/44 天然通过，故接线当下零行为变更；它是防「下次开始编」。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/services/evidence_in_chapter.dart'
    show evidenceInChapter;
import 'package:writingcoach/services/merge_convergence.dart'
    show mergeOutputConvergence;
import 'package:writingcoach/services/message_card_service.dart'
    show DiagnosisSyndromeCard;
import 'package:writingcoach/types/teaching_types.dart' show ParsedDiagnosis;

/// 只留逐字命中本章正文的引文（共享判据在本模块的唯一消费点）。
List<String> backedEvidenceOnly(List<String> evidence, String chapterText) => [
  for (final e in evidence)
    if (evidenceInChapter(e, chapterText)) e,
];

/// 诊断 → 卡片展示用症候行（顺序与收敛规则见文件头注释）。
///
/// [withdrawnIds]：跨片复核撤回的症候 ID（匹配 `Syndrome.syndromeId`），
/// 只从展示集合剔除；落库集合与顺序不变（复核撤回 ≠ 数据不存在）。
List<DiagnosisSyndromeCard> syndromeCardsForDisplay(
  ParsedDiagnosis diagnosis, {
  String? chapterText,
  List<String>? withdrawnIds,
}) {
  final gate = chapterText?.trim().isNotEmpty ?? false;
  final withdrawn = withdrawnIds?.toSet() ?? const <String>{};
  final keptSyndromes = diagnosis.syndromes
      .where((s) => !withdrawn.contains(s.syndromeId))
      .toList();
  return mergeOutputConvergence(keptSyndromes).displayed
      .map(
        (s) => DiagnosisSyndromeCard(
          syndromeId: s.syndromeId,
          name: s.name,
          severity: s.severity.value,
          evidenceCount: s.evidence.length,
          evidence: gate
              ? backedEvidenceOnly(s.evidence, chapterText!)
              : s.evidence,
          // 批次 N10：透传症候教学解释（此前 payload 未接，用户侧不可见）。
          explanation: s.explanation,
          // W-19-A：透传干预价值档位（null = 未评定，渲染层可空缺）。
          interventionValue: s.interventionValue,
          // W-15-B：透传跨块因果缺口标记（true ⇒ 渲染「暂时无法判断」徽标）。
          pendingContext: s.pendingContext,
          // W-49：透传「对读者的影响」（合并层已 merge，此处只往下传）。
          readerImpact: s.readerImpact,
          // T-20261021-01：透传形态两要素（parser 已归一化；
          // null = 无形态证据 ⇒ 渲染层不显示「形态：」行）。
          formFactCount: s.formFactCount,
          formStructure: s.formStructure,
        ),
      )
      .toList();
}
