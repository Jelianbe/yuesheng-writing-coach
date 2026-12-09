// ─────────────────────────────────────────────────────────────
// focus_resolver_fallback_steps — 教学焦点 fallback 链 + 资格闸集群（R-019 职责级外提）
//
// 本文件承载「6 项校验未命中后，按 5.4.2 优先级表选 fallback」的整条链路，
// 以及 ADR-0008 资格闸（档 A/档 B 排序比较器）。经全库调用点核对：该集群仅被
// fallback 路径使用，公共解析器 resolveTeachingFocus 不引用其中任何私有符号，
// 故可整体外提为独立库（评审 fallback 条款：能外提即外提）。
//
// 跨库调用点：focus_resolver.dart 的 _fallbackOutput → [selectFallback]。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';

import '../types/teaching_types.dart';
import 'syndrome_registry.dart';
import 'syndrome_skill_levels.dart';

/// 批次6（6.4 O5）：静默跳过 debug 计数器——沉淀「断链」可见性，
/// 不改跳过行为（focus 未激活 = 教学断链，便于排查为什么没注入 L3）。
int _silentSkipCount = 0;

/// 记录静默跳过日志（仅 kDebugMode 输出）
void _traceSilentSkip(String reason) {
  if (kDebugMode) {
    _silentSkipCount++;
    debugPrint('[FocusResolver] 静默跳过 #$_silentSkipCount：$reason');
  }
}

const Map<Severity, int> _kSeverityRank = {
  Severity.l3: 3,
  Severity.l2: 2,
  Severity.l1: 1,
};

// ── ADR-0008 焦点资格闸（T-20261017-01）──────────────────────────
//
// 资级两档，由注册表现有 QuantityTag 派生（零新映射表）：
//   档 A（直接教学类）= QuantityTag.wordChoice —— 基础语病/用词错，
//        客观可验证、改了就见效 ⇒ 无条件焦点资格；
//   档 B（其余一切）= underwritten / overwritten / 无标签 ——
//        条件资格：仅 confirmed 态或 severity==L3 时可胜过档 A。
//
// 资格级只回答「该不该优先抢焦点位」，不是症候价值评级（R-009）。
// 优先级 1（confirmed 池）不受资格闸约束：学员已确认 = 自愿学。
//
// W-23 实证动因（DECISIONS §4-209）：GT 的 L1 真病灶（X04 P018）
// 检出 6/10、进候选 6/6，但 severity 单键排序下 0/6 胜出——
// 全库 P018 进候选 86 次仅胜 1 次。

/// 档 A 无条件资格的量维度集合（ADR-0008 §2.1）。
const Set<QuantityTag> _kDirectTeachingTags = {QuantityTag.wordChoice};

/// 资格级：档 A = 1，档 B = 0（首键降序 ⇒ 档 A 先于档 B）。
int _eligibilityRank(FocusProblem p) {
  final tag = quantityTagOf(p.syndromeId);
  return tag != null && _kDirectTeachingTags.contains(tag) ? 1 : 0;
}

/// 档 B 是否获得本轮胜出资格（ADR-0008 §2.1：confirmed 态或 L3）。
///
/// ★ 治理续批第二批（2026-10-20 · R-027 批准）增**第三通道**（v2 密度条件）：
/// 形态证据 bulk（组合⑤双要素成立）⇒ 档 B 获资格。
///
/// ⚠️ **只加正向、不设负向**（一次一变量）：
///   规格里「不设负向」不是措辞——本函数**不存在**任何撤销 confirmed / L3
///   资格的分支（mention 形态不会撤既有资格），可由护栏 R8 逐分支断言。
bool _tierBEligible(FocusProblem p) {
  return p.confirmationStatus == ConfirmationStatus.confirmed ||
      p.severity == Severity.l3 ||
      _formEvidenceBulk(p);
}

/// ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态证据资格（v2 第三通道）。
///
/// 规则 = 组合⑤判据在**代码侧**的同一表达（双要素缺一不可）：
///   要素 (a) form_fact_count ≥ [kFormBulkMinFacts]（成段多事实）
///   要素 (b) form_structure ∈ [kFormStructureBulk]（论文式 / 被打断）
///
/// ★ 为什么阈值是 3（不是拍脑袋）：
///   组合⑤判据正文（T-20261014-12 落 manual_1 P002 段）即「成段多事实 ≥3 条 +
///   结构标记」；本常量是该既有判据的**代码转写**，不是新阈值。
///   ⚠️ 严禁改成可派生量（如 evidence.length / severity）——W-23 数据已否证
///   （两锚点 evidence 均为 3 条而形态相反；X01|t07|r1 = 3 事实但不成形）。
///
/// ★ null = 无证据 = v1 行为（存量行 / 非量形式症候 / LLM 未输出）：
///   任一要素为 null ⇒ 直接 false ⇒ 闸行为与 v1 逐分支一致 ⇒ 上线初态零行为变更。
bool _formEvidenceBulk(FocusProblem p) {
  final fc = p.formFactCount;
  final fs = p.formStructure;
  if (fc == null || fs == null) return false;
  return fc >= kFormBulkMinFacts && kFormStructureBulk.contains(fs);
}

/// 组合⑤要素 (a) 阈值：成段多事实 ≥ 3 条（判据正文既有数字，非新阈值）。
const int kFormBulkMinFacts = 3;

/// 组合⑤要素 (b) 的「可成倾泻」结构标记集合（论文式）。
/// ⚠️ `narrative`（叙事流内、无结构标记）**不在**此集合 ⇒ 旁白交代型不成形。
///
/// ★ 2026-10-23 收窄（T-20261018-05 X01 零放大 · 舰长「都批」· 方案 A）：
/// `interruption`（读者关切处被打断）**移出本集合**。实测依据
/// （`.ai/reports/2026-10-20-X01零放大-方案寻优实测.md`）：interruption
/// 通道把 P002 焦点从 v1 的 41 格放大到 77 格，其中 X01|t07|r1 的 GT
/// 焦点 = P018（多数 confirmed）却被 P002 抢占（红线违规）；收窄后
/// X01 归 0、X22 保 9 格、焦点丢失格 0、+7 真收益 / −1 真损失
/// （唯一真损失格 X18|t07|r5，GT=P002，已登记于该报告 §五）。
/// 组合⑤正文「≥3 条 + 结构标记」的「结构标记」以论文式（expository）
/// 为唯一形态——「被打断」是叙事位置属性，非结构形态，不构成倾泻表征。
const Set<String> kFormStructureBulk = {'expository'};

/// 资格闸排序比较器（ADR-0008 §2.1 双键）：(资格级 DESC, severity DESC)。
///
/// 档 A 之间仍按 severity 断高下；档 B 对档 A 仅在获得资格时可比，
/// 否则档 A 恒先。confirmed 态在优先级 2/3 中不会出现（优先级 1 已
/// 截流），此处 _tierBEligible 的 confirmed 分支是对「fallback 池内
/// 既有语义」的保守兼容，不改变既有层级路径。
int _eligibilityCompare(FocusProblem a, FocusProblem b) {
  final ra = _eligibilityRank(a);
  final rb = _eligibilityRank(b);
  if (ra != rb) {
    // 异档：档 B 只有获资格时才可能压过档 A —— 但排序阶段逐对比较
    // 无法感知「对方是谁」，故档 B 的资格判定看自身：未获资格的档 B
    // 排在所有档 A 之后（ra>rb ⇒ a 先），获资格的档 B 保持 severity
    // 语义（由下方 severity 次键统一裁决，行首键平局时自然回落）。
    final aTierA = ra == 1;
    final bTierA = rb == 1;
    if (aTierA != bTierA) {
      // 一 A 一 B：B 未获资格 ⇒ A 先；B 获资格 ⇒ 回落 severity 比较。
      if (aTierA && !_tierBEligible(b)) return -1;
      if (bTierA && !_tierBEligible(a)) return 1;
      // B 获资格 ⇒ 与 A 平起，severity 次键裁决。
    }
  }
  final sv = _kSeverityRank[b.severity]! - _kSeverityRank[a.severity]!;
  if (sv != 0) return sv;
  // severity 平局时资格级作稳定次序（档 A 先）。
  return rb - ra;
}

/// 批次60：软引导——在已排序候选中优先选「层级 ≤ 学员当前层级+1」的症候。
///
/// 全部越级时回退全候选（层级是引导不是拦截，AI 自主判断优先）。
FocusProblem _preferLevelAppropriate(
  List<FocusProblem> sorted,
  SkillLevel? studentSkillLevel,
) {
  if (studentSkillLevel == null || sorted.isEmpty) return sorted.first;
  final maxLevel = studentSkillLevel.index + 2; // 当前层级+1（L1 index 0 → 上限 L2）
  final appropriate = sorted.where((p) {
    final level = skillLevelOf(p.syndromeId);
    if (level == null) return true; // 未知层级不拦截
    return level.index + 1 <= maxLevel;
  }).toList();
  return (appropriate.isNotEmpty ? appropriate : sorted).first;
}

/// 资格闸 reason 片段（ADR-0008）：资格=直接教学/条件。
///
/// ★ 治理续批第二批（2026-10-20 · R-027 批准）：档 B 且走 v2 形态通道时
/// 追加形态子句（如「条件(形态:成段多事实+论文式)」），
/// 使 focus_reason 可解释（v1 同款纪律：判据要留痕）。
/// ⚠️ 留痕必须含**所依据的两字段值**（条数 + 结构标记），
/// 否则事后无法复核「凭什么判成 bulk」。
String _eligibilityLabel(FocusProblem p) {
  if (_eligibilityRank(p) == 1) return '直接教学';
  if (_formEvidenceBulk(p)) {
    return '条件(形态:成段多事实+${_formStructureLabel(p.formStructure)})';
  }
  return '条件';
}

/// 形态结构标记 → 中文标签（reason 留痕用；未知值原样透出，不静默兜底）。
String _formStructureLabel(String? structure) => switch (structure) {
  'expository' => '论文式',
  'interruption' => '读者关切处被打断',
  'narrative' => '叙事流内',
  _ => structure ?? '未知',
};

/// Fallback 优先级表（5.4.2）
/// rejected / ignored / resolved 症候永远不进入候选池
({String? id, String reason}) selectFallback(
  List<FocusProblem> problems, {
  SkillLevel? studentSkillLevel,
}) {
  if (problems.isEmpty) {
    _traceSilentSkip('活跃症候列表为空，不注入 L3');
    return (id: null, reason: '活跃症候列表为空，不注入 L3');
  }

  final candidates = _activeFallbackCandidates(problems);
  if (candidates.isEmpty) {
    _traceSilentSkip('无可用 active 症候（全部 rejected/ignored/resolved），不注入 L3');
    return (
      id: null,
      reason: '无可用 active 症候（全部 rejected/ignored/resolved），不注入 L3',
    );
  }

  final confirmedPick = _pickConfirmedFallback(candidates, studentSkillLevel);
  if (confirmedPick != null) return confirmedPick;

  final suspectedPick = _pickSuspectedFallback(candidates, studentSkillLevel);
  if (suspectedPick != null) return suspectedPick;

  return _pickAnyActiveFallback(candidates, studentSkillLevel);
}

/// 候选池：排除 rejected / ignored / resolved（5.4.2 候选口径）。
List<FocusProblem> _activeFallbackCandidates(List<FocusProblem> problems) {
  return problems
      .where(
        (p) =>
            p.status == 'active' &&
            p.confirmationStatus != ConfirmationStatus.rejected &&
            p.confirmationStatus != ConfirmationStatus.ignored,
      )
      .toList();
}

/// 优先级 1：confirmed + active，按 severity DESC, confirmed_at DESC。
({String? id, String reason})? _pickConfirmedFallback(
  List<FocusProblem> candidates,
  SkillLevel? studentSkillLevel,
) {
  final confirmed = candidates
      .where((p) => p.confirmationStatus == ConfirmationStatus.confirmed)
      .toList();
  if (confirmed.isEmpty) return null;
  confirmed.sort((a, b) {
    final sv = _kSeverityRank[b.severity]! - _kSeverityRank[a.severity]!;
    if (sv != 0) return sv;
    return (b.confirmedAt ?? 0) - (a.confirmedAt ?? 0);
  });
  final picked = _preferLevelAppropriate(confirmed, studentSkillLevel);
  return (
    id: picked.syndromeId,
    reason:
        'fallback 优先级 1（confirmed + active）：选 ${picked.syndromeId}（severity=${picked.severity.value}${studentSkillLevel != null ? '，层级≤学员当前+1' : ''}）',
  );
}

/// 优先级 2：suspected + active，按 (资格级, severity) DESC（ADR-0008 资格闸）。
({String? id, String reason})? _pickSuspectedFallback(
  List<FocusProblem> candidates,
  SkillLevel? studentSkillLevel,
) {
  final suspected = candidates
      .where((p) => p.confirmationStatus == ConfirmationStatus.suspected)
      .toList();
  if (suspected.isEmpty) return null;
  suspected.sort(_eligibilityCompare);
  final picked = _preferLevelAppropriate(suspected, studentSkillLevel);
  return (
    id: picked.syndromeId,
    reason: _fallbackReason(
      2,
      'suspected + active',
      picked,
      studentSkillLevel: studentSkillLevel,
    ),
  );
}

/// 优先级 3：任意 active，按 (资格级, severity) DESC（ADR-0008 资格闸）。
({String? id, String reason}) _pickAnyActiveFallback(
  List<FocusProblem> candidates,
  SkillLevel? studentSkillLevel,
) {
  candidates.sort(_eligibilityCompare);
  final picked = _preferLevelAppropriate(candidates, studentSkillLevel);
  return (
    id: picked.syndromeId,
    reason: _fallbackReason(
      3,
      'active',
      picked,
      studentSkillLevel: studentSkillLevel,
    ),
  );
}

/// 优先级 2/3 的 fallback reason（ADR-0008 资格闸文案，R-019 拆出）。
String _fallbackReason(
  int priority,
  String scope,
  FocusProblem picked, {
  SkillLevel? studentSkillLevel,
}) {
  return 'fallback 优先级 $priority（$scope）：选 ${picked.syndromeId}'
      '（severity=${picked.severity.value}，资格=${_eligibilityLabel(picked)}'
      '${studentSkillLevel != null ? '，层级≤学员当前+1' : ''}）';
}
