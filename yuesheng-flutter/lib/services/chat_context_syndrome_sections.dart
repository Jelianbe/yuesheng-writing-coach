// ─────────────────────────────────────────────────────────────
// chat_context_syndrome_sections — 活跃症候上下文分级注入段（R-019 职责级外提）
//
// 本文件承载「结构化 L3 症候详情上下文」的全部段构建：值类型（视图/焦点
// 上下文/证据/焦点来源）+ 排序、预算分级、focus/非 focus/legacy 段、
// 截断提示与来源标注头部。经全库调用点核对：该集群仅被
// chat_context_builder.dart 的 buildStructuredSyndromeContext 编排调用，
// 公共装配器保留在父文件，段构建整体外提为独立库。
//
// 无反向依赖：本库不 import 父文件（避免新增循环导入环），父文件单向 import
// 并回导此处的公开值类型，供 message_injector / style_technique_router 等
// 既有消费方继续经 chat_context_builder.dart 取到。
// ─────────────────────────────────────────────────────────────

import '../config/shared_constants.dart';
import '../types/teaching_types.dart';
import 'evidence_in_chapter.dart' show sliceCompare;
import 'syndrome_knowledge_base.dart' show getSyndromeContent;
import 'technique_knowledge_base.dart' show getTechniquesBySyndrome;

/// 教学焦点上下文（focus-resolver 输出）
class ActiveFocusContext {
  final String? focusId;
  final FocusSource source;
  final String reason;

  const ActiveFocusContext({
    required this.focusId,
    required this.source,
    required this.reason,
  });
}

/// 焦点来源
enum FocusSource {
  aiSuggested('ai_suggested'),
  userOverride('user_override'),
  fallback('fallback'),
  none('none');

  final String value;
  const FocusSource(this.value);
}

/// 症候证据信息
class SyndromeEvidence {
  final List<String> evidence;
  final String explanation;

  /// 未核引文原文串（T-20261215-02 · B 方案）：本轮已测、`verified=false` 的引文；
  /// 上下文注入时剔除（不把未核引文带给 LLM）。未测 / 旧行 ⇒ 空表（回退现状）。
  final List<String> unverifiedEvidence;

  /// 诊断时间戳。**全仓当前无任何读点**（`grep diagnosedAt` 只命中声明与构造），
  /// 本批旁路回读不再为此多取一列，缺省 0；接线前若要用须由回读侧传真值。
  final int diagnosedAt;

  const SyndromeEvidence({
    required this.evidence,
    required this.explanation,
    this.unverifiedEvidence = const [],
    this.diagnosedAt = 0,
  });
}

/// 活跃症候视图（用于上下文构建）
class ActiveSyndromeView {
  final String syndromeId;
  final String syndromeName;
  final Severity severity;
  final ConfirmationStatus? confirmationStatus;

  /// P0-3：学员最近一次质疑此症候时填写的理由（来自 teaching_history.disputeReason）。
  /// 非空时在症候段标注「学员已质疑，勿再主动展开」，并把理由带给 LLM。
  final String? disputeReason;

  const ActiveSyndromeView({
    required this.syndromeId,
    required this.syndromeName,
    required this.severity,
    this.confirmationStatus,
    this.disputeReason,
  });
}

/// 确认状态 → 中文标注（P1-3 口径对齐 focus_resolver 候选池）。
String confirmLabel(ConfirmationStatus? status) {
  switch (status) {
    case ConfirmationStatus.confirmed:
      return '已确认';
    case ConfirmationStatus.rejected:
      return '学员已质疑·勿再主动展开';
    case ConfirmationStatus.ignored:
      return '已忽略';
    // R-027（治 §4-194 病灶二）：注入侧补 dismissed 独立态。
    // dismissed = 学员永久关闭/类型声明「不适用」（绑定 disabledIds），
    // 与 rejected（质疑）语义不同——不得再与质疑态混用。4 态 → 5 态。
    case ConfirmationStatus.dismissed:
      return '已永久关闭·勿再提及该症候';
    case ConfirmationStatus.suspected:
    case null:
      return '待确认';
  }
}

/// 单条症候段：focus / 非 focus 预算分级 / legacy 三选一；预算不足返回 null（计入 skipped）。
///
/// P0-3：学员质疑理由 → LLM 的**唯一**落点是 [buildFullSyndromeSummary]
/// 的非 focus 摘要行尾（见本文件 `（学员理由：…）` 的 disputeSuffix 构造）。
/// 此处曾有一份同款 `disputeNote` 局部变量但从未被读取 —— ADR-C111 删除
/// （死代码，零行为变更）；若要再挂一次，请改那里而不是在这里重算。
String? buildSectionForProblem(
  ActiveSyndromeView p,
  String confirmLabel,
  bool focusEnabled,
  bool hasActiveFocus,
  String? focusId,
  Map<String, SyndromeEvidence>? evidenceMap,
  int usedBudget, {
  String? chapterText,
}) {
  final isFocus = focusEnabled && p.syndromeId == focusId;

  if (isFocus) {
    return buildFocusSyndromeSection(
      p,
      confirmLabel,
      evidenceMap,
      chapterText: chapterText,
    );
  } else if (hasActiveFocus) {
    final remaining = nonFocusRemainingBudget(usedBudget);
    if (remaining >= 100) {
      return buildFullSyndromeSummary(p, confirmLabel, evidenceMap);
    } else if (remaining >= 40) {
      return buildMinimalSyndromeLine(p, confirmLabel);
    } else {
      return null;
    }
  } else {
    return buildLegacySyndromeSection(
      p,
      confirmLabel,
      evidenceMap,
      chapterText: chapterText,
    );
  }
}

/// 非 focus 剩余预算 = min(总预算 - 已用, 非焦点摘要池上限)（R-019 二次拆）。
int nonFocusRemainingBudget(int usedBudget) {
  return (ContextBudget.syndromeSectionBudget - usedBudget).clamp(
    0,
    ContextBudget.nonFocusSummaryPoolBudget,
  );
}

/// 症候排序：severity 高→低；focus 症候排最前（若启用分级注入）（R-019 拆出）。
List<ActiveSyndromeView> sortProblemsForInjection(
  List<ActiveSyndromeView> problems,
  String? focusId,
) {
  const severityRank = {Severity.l3: 3, Severity.l2: 2, Severity.l1: 1};
  final sorted = List<ActiveSyndromeView>.from(problems)
    ..sort(
      (a, b) =>
          (severityRank[b.severity] ?? 0) - (severityRank[a.severity] ?? 0),
    );
  if (focusId == null) return sorted;
  sorted.sort((a, b) {
    final aFocus = a.syndromeId == focusId ? 1 : 0;
    final bFocus = b.syndromeId == focusId ? 1 : 0;
    if (aFocus != bFocus) return bFocus - aFocus;
    return (severityRank[b.severity] ?? 0) - (severityRank[a.severity] ?? 0);
  });
  return sorted;
}

/// 证据过滤闸（G-17 · 2026-12-13 · A 类）：只留「逐字落在本章正文里」的引文。
///
/// 复用 A 版 [sliceCompare] 四态，只认 exact / sameWords（`SliceCompareResult.inSource`）；
/// `altered`（像但不对）、`notFound`（编造）一律丢弃。
///
/// **无正文 ⇒ 返回空表（fail-closed）**：`untested` 是「未测」，不是「有据」——
/// 放行等于把「没核」读成「已核」，与 F-04 同型（本项目反复吃过的亏）。
/// 短引文（< 4 字）在 [sliceCompare] 侧即落 `skipped`，同样不进。
List<String> backedQuotes(List<String> quotes, String? chapterText) {
  if (chapterText == null || chapterText.trim().isEmpty) {
    return const <String>[];
  }
  return quotes
      .where((q) => sliceCompare(q, chapterText).inSource)
      .toList(growable: false);
}

/// 证据文本：取前 2 条、单条 60 字截断（R-019 拆出）。
///
/// G-17（2026-12-13）：入参增 [chapterText]，经 [backedQuotes] 做过滤闸。
/// **未核 / 编造 / 片段不足 ⇒ 返回空串**，不进装配文本。调用方不传正文（现网
/// 即是如此）时行为与改动前逐字一致（两者都返回 `''`）。
String buildEvidenceText(
  Map<String, SyndromeEvidence>? evidenceMap,
  String syndromeId, {
  String? chapterText,
}) {
  final evidence = evidenceMap?[syndromeId];
  if (evidence == null || evidence.evidence.isEmpty) return '';
  // T-20261215-02 · B 方案：已测症候的未核引文先剔除，不注入上下文；
  // 未测（未核表为空）回退现状闸。
  final unverified = evidence.unverifiedEvidence;
  final verifiedOnly = evidence.evidence
      .where((q) => !unverified.contains(q))
      .toList();
  final backed = backedQuotes(verifiedOnly, chapterText);
  if (backed.isEmpty) return '';
  final truncated = backed
      .take(2)
      .map((e) => e.length > 60 ? '${e.substring(0, 60)}...' : e)
      .join(' / ');
  return '\n> 文本证据："$truncated"\n';
}

/// focus 症候完整注入段（R-019 拆出）。
String buildFocusSyndromeSection(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap, {
  String? chapterText,
}) {
  final syndromeContent = getSyndromeContent([p.syndromeId]);
  final techniqueSection = getTechniquesBySyndrome([p.syndromeId]);
  final evidenceText = buildEvidenceText(
    evidenceMap,
    p.syndromeId,
    chapterText: chapterText,
  );
  return '### ★ 当前教学焦点 ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]\n$evidenceText\n$syndromeContent$techniqueSection';
}

/// 非 focus 完整摘要：ID + 名称 + severity + 确认状态 + 一句诊断理由（R-019 拆出）。
String buildFullSyndromeSummary(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap,
) {
  final evidence = evidenceMap?[p.syndromeId];
  final reason = evidence?.explanation != null
      ? truncateToOneLine(evidence!.explanation, 80)
      : '';
  final reasonText = reason.isNotEmpty ? '：$reason' : '';
  final disputeSuffix = (p.disputeReason != null && p.disputeReason!.isNotEmpty)
      ? '（学员理由：${p.disputeReason}）'
      : '';
  return '- ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]$reasonText$disputeSuffix';
}

/// 非 focus 极简列表行（R-019 拆出）。
String buildMinimalSyndromeLine(ActiveSyndromeView p, String confirmLabel) {
  return '- ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]';
}

/// 向后兼容全量注入段（仅测试使用，生产代码必传 activeFocus）（R-019 拆出）。
String buildLegacySyndromeSection(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap, {
  String? chapterText,
}) {
  final syndromeContent = getSyndromeContent([p.syndromeId]);
  final techniqueSection = getTechniquesBySyndrome([p.syndromeId]);
  final evidenceText = buildEvidenceText(
    evidenceMap,
    p.syndromeId,
    chapterText: chapterText,
  );
  return '### ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]\n$evidenceText\n$syndromeContent$techniqueSection';
}

/// 预算截断提示段（X-043 P1）（R-019 拆出）。
String buildTruncationNotice(List<String> skippedIds) {
  return '### 预算截断提示（X-043 P1）\n'
      '由于本轮症候段预算 ${ContextBudget.syndromeSectionBudget} chars 耗尽，'
      '以下症候未注入详情：${skippedIds.join('、')}。'
      '回复时不要主动展开这些症候；如需诊断请引导学员聚焦当前教学焦点。';
}

/// H6 动作1（2026-10-14 舰长批准）：prior_diagnosis 元信息标注。
///
/// 活跃症候中存在「待确认」（= 上一轮模型报出、未经用户确认，suspected/
/// null）条目时，在注入头部追加来源标注，防既有结论无溯源、被当「成立」
/// 依据复用（批1 H6 三路证实）。confirmed/rejected/ignored/dismissed 均
/// 为用户已裁决状态，不受此标注约束（用户主权 R-009）；rejected 另有
/// 「学员已质疑」独立标注链路（P0-3），此处不重复包裹。
String buildPriorDiagnosisMetaNote(List<ActiveSyndromeView> problems) {
  final hasSuspected = problems.any(
    (p) =>
        p.confirmationStatus == null ||
        p.confirmationStatus == ConfirmationStatus.suspected,
  );
  if (!hasSuspected) return '';
  return '### 来源标注（prior_diagnosis 元信息）\n\n'
      '下方标注 [待确认] 的条目是上一轮模型自身输出，未经用户确认，'
      '不得单独作为「成立」依据；[已确认] 等条目为用户已裁决的诊断，'
      '不受此标注约束。';
}

/// 头部 + prior_diagnosis 来源标注合成（R-019 拆出，原在 chat_context_builder）。
///
/// H6 动作1（2026-10-14 舰长批准）：prior_diagnosis 元信息标注 —— 批1 H6 三路证实
/// 既有结论无溯源、run4/6 实拍 24 样本 suspected 全部落库待注入，须在头部标注来源。
String composeHeaderWithPriorMeta(
  String header,
  List<ActiveSyndromeView> problems,
) {
  final metaNote = buildPriorDiagnosisMetaNote(problems);
  return metaNote.isEmpty ? header : '$header\n\n$metaNote';
}

/// 症候段头部说明（R-019 拆出）。
String buildSyndromeHeader(
  bool focusEnabled,
  bool hasActiveFocus,
  ActiveFocusContext? activeFocus,
  String? focusId,
) {
  if (focusEnabled) {
    final af = activeFocus!;
    final sourceLabel = {
      FocusSource.aiSuggested: 'AI 建议',
      FocusSource.userOverride: '学员选择',
      FocusSource.fallback: '系统兜底',
      FocusSource.none: '无',
    }[af.source]!;
    return '## 活跃症候详情（教学焦点：$focusId，来源：$sourceLabel）\n\n'
        '当前教学焦点已激活，下方★标记的症候注入完整定义、技法与证据，请围绕该症候展开教学。\n'
        '其余症候仅提供概览（无完整定义、无证据、无技法），供你了解全局，不要主动展开。\n\n'
        '学员确认状态标注在方括号中：[待确认] 或 [已确认]。'
        '方括号里的 [L1]/[L2]/[L3] 是内部档位，不是给学员看的词。';
  }
  if (hasActiveFocus) {
    return '## 活跃症候概览（未激活教学焦点）\n\n'
        '本轮未激活教学焦点，仅提供症候概览（无完整定义、无证据、无技法）。'
        '请在下一轮 teaching_plan.current_teaching_focus_id 中明确教学重点。';
  }
  return '## 活跃症候详情（按严重度排序）\n\n'
      '以下是本会话中已识别的文本特征及详细说明。每条特征包含证据、定义和对应教学方法。\n'
      '学员确认状态标注在方括号中：[待确认] 或 [已确认]。'
      '方括号里的 [L1]/[L2]/[L3] 是内部档位，不是给学员看的词。';
}

/// 症候段落构建：按预算分级注入（X-043 P1）（R-019 二次拆）。
/// focus 完整注入优先消耗预算；非 focus 按剩余预算决定粒度：
///   剩余≥100 → 完整摘要；100>剩余≥40 → 极简列表；剩余<40 → 跳过（截断）。
({List<String> sections, List<String> skippedIds}) buildSyndromeSections(
  List<ActiveSyndromeView> sortedProblems,
  bool focusEnabled,
  bool hasActiveFocus,
  String? focusId,
  Map<String, SyndromeEvidence>? evidenceMap, {
  String? chapterText,
}) {
  var usedBudget = 0;
  final sections = <String>[];
  final skippedIds = <String>[];

  for (final p in sortedProblems) {
    final label = confirmLabel(p.confirmationStatus);
    final section = buildSectionForProblem(
      p,
      label,
      focusEnabled,
      hasActiveFocus,
      focusId,
      evidenceMap,
      usedBudget,
      chapterText: chapterText,
    );
    if (section == null) {
      skippedIds.add(p.syndromeId);
    } else {
      sections.add(section);
      usedBudget += section.length;
    }
  }
  return (sections: sections, skippedIds: skippedIds);
}

/// 将文本截断为一行（按句号/分号分割取第一句，超长时追加省略号）。
String truncateToOneLine(String text, int maxLen) {
  final firstSentence = RegExp(r'[。；;\n]').firstMatch(text);
  final first = firstSentence != null
      ? text.substring(0, firstSentence.start)
      : text;
  if (first.length <= maxLen) return first;
  return '${first.substring(0, maxLen)}...';
}
