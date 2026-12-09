/// Chat 上下文构建工具
///
/// 从 chat-service.ts 拆出，负责构建注入 system prompt 的各类上下文：
/// - 引用内容（作品/章节/文件）预算分配与截断
/// - 附属文件上下文格式化
/// - 活跃症候上下文格式化（分级注入）
/// - 智能截断工具
///
/// 真源：yuesheng-android/src/services/chat-context-builder.ts
library;

import 'dart:convert';

import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/services/conflict_detector.dart';
import 'package:writingcoach/services/dialogue_tag_detector.dart';
import 'package:writingcoach/services/event_causality_detector.dart';
import 'package:writingcoach/services/grammar_lexical_detector.dart';
import 'package:writingcoach/services/subplot_closure_detector.dart';
import 'package:writingcoach/services/syndrome_knowledge_base.dart';
// R-027：F-block 内嵌 P-code → registry 判据名运行时查询（不再硬编码中文名）。
import 'package:writingcoach/services/syndrome_registry.dart';
import 'package:writingcoach/services/technique_knowledge_base.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/contracts/material_capability.dart';
import 'decode_guard.dart';
import 'observation_budget.dart';

export 'package:writingcoach/contracts/material_capability.dart';

// ─── 附属文件上下文 ───────────────────────────────────────────

/// 附属文件上下文格式化（V3.1 — A-1 token 止血）。
///
/// 不再全量注入书籍下所有文件的完整内容（token 爆炸源）：改为「标题 + 200 字开头摘要」
/// 的清单式注入。完整内容仍由用户 @ 引用路径按需获取（见引用注入循环 file 分支）。
String? formatAttachedFilesContext(List<AttachedFileInfo> files) {
  if (files.isEmpty) return null;

  const summaryLen = 200;
  const header =
      '\n## 当前书籍文件（摘要）\n\n'
      '以下是你所关联书籍下的参考文件清单及开头摘要。'
      '需要某文件完整内容时，请引导用户通过 @ 引用该文件，而非在此全量展开。\n\n';

  final body = StringBuffer();
  for (final f in files) {
    final roleLabel = f.fileRole == 'outline'
        ? '大纲'
        : f.fileRole == 'material'
        ? '素材'
        : '常规';
    final summary = f.content.length > summaryLen
        ? '${f.content.substring(0, summaryLen)}…（更多内容可通过 @ 引用获取）'
        : f.content;
    body.writeln('### ${f.fileName}（$roleLabel）');
    body.writeln(summary);
    body.writeln();
  }

  final bodyStr = body.toString();
  return bodyStr.isNotEmpty ? '$header$bodyStr' : null;
}

// ─── 活跃症候上下文（分级注入） ──────────────────────────────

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
  final int diagnosedAt;

  const SyndromeEvidence({
    required this.evidence,
    required this.explanation,
    required this.diagnosedAt,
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

/// 构建结构化的 L3 症候详情上下文（按症候组织，合并症候定义+证据+技法）
///
/// P2-v3 B4：按 focus 分级注入（设计文档 5.6）：
/// - focus 症候：完整 L3 定义 + 完整技法 + evidence
/// - 非 focus 症候：ID + 名称 + severity + 确认状态 + 一句诊断理由（无 evidence、无 L3、无技法）
/// - activeFocus 为 null：向后兼容，全部完整注入（旧调用方）
/// - activeFocus.focusId 为 null：无激活 focus，全部简化注入
///
/// 注意：批次 22 已接入症候/技法知识库（syndrome_knowledge_base / technique_knowledge_base），
/// focus 症候的 L3 定义和技法内容由 `_getSyndromeContent` / `_getTechniqueContent` 真实注入。
///
/// 2026-08-18 批次（文笔画像→技法旁路路由）：新增可选 [styleTechniqueSection]，
/// 由调用方经 style_technique_router 产出后传入，追加在症候段之后（null=不注入）。
///
/// 2026-08-27 X-043：症候/技法段独立预算 + 优先级截断（T-06 Lorebook 独立预算）。
/// focus 症候完整注入不可裁；非 focus 按剩余预算决定粒度（完整摘要/极简列表/跳过）。
///
/// 设计哲学：X-043 P2 关键词触发扫描已评估后取消。月笙症候知识是「诊断结果驱动」
/// （detector 扫描写作文本 → activeProblems → 注入教学知识），不是酒馆 Lorebook 的
/// 「主题词驱动」（用户提主题词 → 注入世界观知识）。两者语义结构不匹配：
/// - 用户聊天中不会说症候名（如「情绪标签化」），子串匹配命中率低且易误命中
/// - 即使命中会造成 activeProblems 与注入知识不一致，违反「输出即契约」哲学
/// - L1 常驻层已含 40 份原子化 Skill，LLM 可自主调用，不需要 Lorebook 预注入
/// - 违反「AI 自主判断能力 > 刻板规则」的设计哲学
/// 详见架构真源 §4.7 T-02 借鉴价值评估 + X-043 台账记录。
String buildStructuredSyndromeContext(
  List<ActiveSyndromeView> problems, {
  Map<String, SyndromeEvidence>? evidenceMap,
  ActiveFocusContext? activeFocus,
  String? styleTechniqueSection,
}) {
  // 判定是否启用分级注入
  final hasActiveFocus = activeFocus != null;
  final focusId = hasActiveFocus ? activeFocus.focusId : null;
  final focusEnabled = focusId != null;
  final sortedProblems = _sortProblemsForInjection(problems, focusId);
  final built = _buildSyndromeSections(
    sortedProblems,
    focusEnabled,
    hasActiveFocus,
    focusId,
    evidenceMap,
  );

  if (built.skippedIds.isNotEmpty) {
    built.sections.add(_buildTruncationNotice(built.skippedIds));
  }
  final header = _buildSyndromeHeader(
    focusEnabled,
    hasActiveFocus,
    activeFocus,
    focusId,
  );
  // H6 动作1（2026-10-14 舰长批准）：prior_diagnosis 元信息标注（批1 H6
  // 三路证实既有结论无溯源、run4/6 实拍 24 样本 suspected 全部落库待注入）。
  final metaNote = _buildPriorDiagnosisMetaNote(sortedProblems);
  final headerWithMeta = metaNote.isEmpty ? header : '$header\n\n$metaNote';
  final body =
      '$headerWithMeta\n\n---\n\n${built.sections.join('\n\n---\n\n')}';

  // 2026-08-18 批次：文笔画像→技法旁路段（无候选时调用方传 null，零成本）
  if (styleTechniqueSection == null || styleTechniqueSection.isEmpty) {
    return body;
  }
  return '$body\n\n---\n\n$styleTechniqueSection';
}

/// 症候段落构建：按预算分级注入（X-043 P1）（R-019 二次拆）。
/// focus 完整注入优先消耗预算；非 focus 按剩余预算决定粒度：
///   剩余≥100 → 完整摘要；100>剩余≥40 → 极简列表；剩余<40 → 跳过（截断）。
({List<String> sections, List<String> skippedIds}) _buildSyndromeSections(
  List<ActiveSyndromeView> sortedProblems,
  bool focusEnabled,
  bool hasActiveFocus,
  String? focusId,
  Map<String, SyndromeEvidence>? evidenceMap,
) {
  var usedBudget = 0;
  final sections = <String>[];
  final skippedIds = <String>[];

  for (final p in sortedProblems) {
    final confirmLabel = _confirmLabel(p.confirmationStatus);
    final section = _buildSectionForProblem(
      p,
      confirmLabel,
      focusEnabled,
      hasActiveFocus,
      focusId,
      evidenceMap,
      usedBudget,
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

/// 确认状态 → 中文标注（P1-3 口径对齐 focus_resolver 候选池）。
String _confirmLabel(ConfirmationStatus? status) {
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
    default:
      return '待确认';
  }
}

/// 单条症候段：focus / 非 focus 预算分级 / legacy 三选一；预算不足返回 null（计入 skipped）。
///
/// P0-3：学员质疑理由 → LLM 的**唯一**落点是 `_buildFullSyndromeSummary`
/// 的非 focus 摘要行尾（见本文件 `（学员理由：…）` 的 disputeSuffix 构造）。
/// 此处曾有一份同款 `disputeNote` 局部变量但从未被读取 —— ADR-C111 删除
/// （死代码，零行为变更）；若要再挂一次，请改那里而不是在这里重算。
String? _buildSectionForProblem(
  ActiveSyndromeView p,
  String confirmLabel,
  bool focusEnabled,
  bool hasActiveFocus,
  String? focusId,
  Map<String, SyndromeEvidence>? evidenceMap,
  int usedBudget,
) {
  final isFocus = focusEnabled && p.syndromeId == focusId;

  if (isFocus) {
    return _buildFocusSyndromeSection(p, confirmLabel, evidenceMap);
  } else if (hasActiveFocus) {
    final remaining = _nonFocusRemainingBudget(usedBudget);
    if (remaining >= 100) {
      return _buildFullSyndromeSummary(p, confirmLabel, evidenceMap);
    } else if (remaining >= 40) {
      return _buildMinimalSyndromeLine(p, confirmLabel);
    } else {
      return null;
    }
  } else {
    return _buildLegacySyndromeSection(p, confirmLabel, evidenceMap);
  }
}

/// 非 focus 剩余预算 = min(总预算 - 已用, 非焦点摘要池上限)（R-019 二次拆）。
int _nonFocusRemainingBudget(int usedBudget) {
  return (ContextBudget.syndromeSectionBudget - usedBudget).clamp(
    0,
    ContextBudget.nonFocusSummaryPoolBudget,
  );
}

/// 症候排序：severity 高→低；focus 症候排最前（若启用分级注入）（R-019 拆出）。
List<ActiveSyndromeView> _sortProblemsForInjection(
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

/// 证据文本：取前 2 条、单条 60 字截断（R-019 拆出）。
String _buildEvidenceText(
  Map<String, SyndromeEvidence>? evidenceMap,
  String syndromeId,
) {
  final evidence = evidenceMap?[syndromeId];
  if (evidence == null || evidence.evidence.isEmpty) return '';
  final truncated = evidence.evidence
      .take(2)
      .map((e) => e.length > 60 ? '${e.substring(0, 60)}...' : e)
      .join(' / ');
  return '\n> 文本证据："$truncated"\n';
}

/// focus 症候完整注入段（R-019 拆出）。
String _buildFocusSyndromeSection(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap,
) {
  final syndromeContent = getSyndromeContent([p.syndromeId]);
  final techniqueSection = getTechniquesBySyndrome([p.syndromeId]);
  final evidenceText = _buildEvidenceText(evidenceMap, p.syndromeId);
  return '### ★ 当前教学焦点 ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]\n$evidenceText\n$syndromeContent$techniqueSection';
}

/// 非 focus 完整摘要：ID + 名称 + severity + 确认状态 + 一句诊断理由（R-019 拆出）。
String _buildFullSyndromeSummary(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap,
) {
  final evidence = evidenceMap?[p.syndromeId];
  final reason = evidence?.explanation != null
      ? _truncateToOneLine(evidence!.explanation, 80)
      : '';
  final reasonText = reason.isNotEmpty ? '：$reason' : '';
  final disputeSuffix = (p.disputeReason != null && p.disputeReason!.isNotEmpty)
      ? '（学员理由：${p.disputeReason}）'
      : '';
  return '- ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]$reasonText$disputeSuffix';
}

/// 非 focus 极简列表行（R-019 拆出）。
String _buildMinimalSyndromeLine(ActiveSyndromeView p, String confirmLabel) {
  return '- ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]';
}

/// 向后兼容全量注入段（仅测试使用，生产代码必传 activeFocus）（R-019 拆出）。
String _buildLegacySyndromeSection(
  ActiveSyndromeView p,
  String confirmLabel,
  Map<String, SyndromeEvidence>? evidenceMap,
) {
  final syndromeContent = getSyndromeContent([p.syndromeId]);
  final techniqueSection = getTechniquesBySyndrome([p.syndromeId]);
  final evidenceText = _buildEvidenceText(evidenceMap, p.syndromeId);
  return '### ${p.syndromeId} ${p.syndromeName} [${p.severity.value}] [$confirmLabel]\n$evidenceText\n$syndromeContent$techniqueSection';
}

/// 预算截断提示段（X-043 P1）（R-019 拆出）。
String _buildTruncationNotice(List<String> skippedIds) {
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
String _buildPriorDiagnosisMetaNote(List<ActiveSyndromeView> problems) {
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

/// 症候段头部说明（R-019 拆出）。
String _buildSyndromeHeader(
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
        '学员确认状态标注在方括号中：[待确认] 或 [已确认]。';
  }
  if (hasActiveFocus) {
    return '## 活跃症候概览（未激活教学焦点）\n\n'
        '本轮未激活教学焦点，仅提供症候概览（无完整定义、无证据、无技法）。\n'
        '请在下一轮 teaching_plan.current_teaching_focus_id 中明确教学重点。';
  }
  return '## 活跃症候详情（按严重度排序）\n\n'
      '以下是本会话中已识别的文本特征及详细说明。每条特征包含证据、定义和对应教学方法。\n'
      '学员确认状态标注在方括号中：[待确认] 或 [已确认]。';
}

// ─── 智能截断 ─────────────────────────────────────────────────

/// 智能截断：保留首尾，中间省略
///
/// 当文本超过 maxChars 时，保留前 [ContextBudget.truncateFrontRatio] 比例和尾部，
/// 中间用省略标记替代。maxChars 过小时直接截断。
String smartTruncate(String text, int maxChars) {
  if (text.length <= maxChars) return text;
  if (maxChars <= ContextBudget.smartTruncateMinThreshold) {
    return text.substring(0, maxChars);
  }

  final omittedEstimate = text.length - maxChars;
  final ellipsis = '\n...（省略 $omittedEstimate 字）\n';
  final ellipsisLen = ellipsis.length;
  final available = maxChars - ellipsisLen;

  final frontLen = (available * ContextBudget.truncateFrontRatio).floor();
  final backLen = available - frontLen;
  final actualOmitted = text.length - frontLen - backLen;
  final finalEllipsis = '\n...（省略 $actualOmitted 字）\n';

  return text.substring(0, frontLen) +
      finalEllipsis +
      text.substring(text.length - backLen);
}

/// 将文本截断为一行（按句号/分号分割取第一句，超长时追加省略号）
String _truncateToOneLine(String text, int maxLen) {
  final firstSentence = RegExp(r'[。；;\n]').firstMatch(text);
  final first = firstSentence != null
      ? text.substring(0, firstSentence.start)
      : text;
  if (first.length <= maxLen) return first;
  return '${first.substring(0, maxLen)}...';
}

/// 关键词片段摘录（O11，批次6 6.5）— A-3 段落锚点化
///
/// 定位 keyword 所在段落（以 `\n` 分段），返回该段落片段：以关键词为锚做句子级截断，
/// 上限 [maxLen]。漂移从字符级降到段落级——编辑前文不影响定位。
/// 未命中 / 关键词为空 / 正文为空 → 返回 null（降级安全，调用方不输出摘录）。
String? findKeywordExcerpt(String content, String keyword, {int maxLen = 120}) {
  if (keyword.isEmpty || content.isEmpty) return null;
  final paras = content.split('\n');
  for (final p in paras) {
    if (p.contains(keyword)) {
      return _truncateAroundKeyword(p, keyword, maxLen);
    }
  }
  return null;
}

/// 以关键词为锚截断为一行：保留关键词及其所在句（到句末分隔符）。
/// 跨行/跨句时不被关键词之前的句号/换行截断（防摘录不含关键词）；
/// 超长时从句头截断并加省略号。
String _truncateAroundKeyword(String snippet, String keyword, int maxLen) {
  final keyIndex = snippet.indexOf(keyword);
  if (keyIndex < 0) return _truncateToOneLine(snippet, maxLen);
  final tail = snippet.substring(keyIndex + keyword.length);
  final tailEnd = RegExp(r'[。；;\n]').firstMatch(tail);
  final clippedTail = tailEnd != null ? tail.substring(0, tailEnd.start) : tail;
  final head = snippet.substring(0, keyIndex);
  final total = head.length + keyword.length + clippedTail.length;
  if (total > maxLen) {
    final headBudget = maxLen - keyword.length - clippedTail.length;
    if (headBudget <= 0) return keyword; // 极端：仅保留关键词
    if (head.length > headBudget) {
      final trimmedHead = head.substring(head.length - headBudget);
      return '…$trimmedHead$keyword$clippedTail';
    }
  }
  return '$head$keyword$clippedTail';
}

/// world 摘录（含省略号）总字符上限（S3 · R1）。
///
/// 与 character 侧 [findKeywordExcerpt] 的 maxLen=120 同口径（对齐两侧规则）；
/// 默认值随 R8 实测报告呈舰长终审（架构 §7-3）。
const int kWorldObservationExcerptMaxChars = 120;

/// world 摘录 120 字截断（S3 · R1）：超 [max] → 前 max-1 字 + 单字符省略号
/// `…`，**总长 ≤ max（含省略号）**。
///
/// 刻意不使用 [_truncateToOneLine]：其先按句末分隔符取首句——多句 evidence
/// 会被砍到首句且不带省略号，既丢信息又违反 R1-AC-1「>120 字 → ≤120 字并带
/// 省略号」。前缀截断语义最直白、可测（架构 §1.1）。省略号与
/// [_truncateAroundKeyword] 同款单字符 `…`（§7-5 摘录格式纪律）。
String _truncateExcerpt(String excerpt, int max) {
  if (excerpt.length <= max) return excerpt;
  return '${excerpt.substring(0, max - 1)}…';
}

/// 摘录后缀（O11，批次6 6.5）：excerpt 非空 → 「（原文：「…」）」，否则空串
/// （正文反查不可得时安全降级，不输出摘录）
String _excerptSuffix(String? excerpt) {
  if (excerpt == null || excerpt.isEmpty) return '';
  return '（原文：「$excerpt」）';
}

/// 世界冲突观察行（ADR-C106 B1/C1）：把世界侧不一致观察格式化为单行，
/// 与人物侧 [buildConflictObservationsContext] 的矛盾行逐字同口径——
/// 「主题」属性：描述（原文：「…」）。世界侧 excerpt 先过 120 字截断
/// （[kWorldObservationExcerptMaxChars]），再拼摘录后缀。
///
/// 抽为公开 helper 的原因：活路径 [buildWorldHitContext]（diagnosis_committer）
/// 此前手拼无 excerpt 的行，与人物侧分裂；私有 `_excerptSuffix`/`_truncateExcerpt`
/// 跨库不可见，故经此公开函数复用同一格式（DRY，不再复制拼法）。
String worldConflictObservationLine(WorldConflictObservation o) =>
    '- 「${o.themeName}」${o.attribute}：${o.description}'
    '${_excerptSuffix(_truncateExcerpt(o.excerpt, kWorldObservationExcerptMaxChars))}';

/// 时序矛盾观察上下文（批次66 B62i，A6 首步，挂 F05/P015 补充）
///
/// 输入 conflict_detector 输出的观察项（同属性不同值，带章节/时间维度）。
/// 无观察项 → 返回 null（调用方不注入，零 token 成本）。
/// 注入措辞遵循 A1 约束：只定位不代改、温和提问、软引导非硬拦截。
String? buildConflictObservationsContext(
  List<ConflictObservation> observations,
) {
  if (observations.isEmpty) return null;

  // S2（R3/R4）：两级预算——先条数上限砍尾（Q3 甲不重排）、后字符预算
  // 累计超限即停；未超限 kept==输入、dropped==0，输出逐字节不变（锚点冻结）。
  final budgeted = ObservationBudget.apply(
    observations
        .map(
          (o) =>
              '- ${o.characterName}「${o.attribute}」：${o.description}'
              '${_excerptSuffix(o.excerpt)}',
        )
        .toList(),
    section: '时序矛盾观察',
  );
  if (budgeted.kept.isEmpty) return null;
  final notice = budgeted.dropped > 0
      ? '\n\n${ObservationBudget.truncationNotice(budgeted.dropped)}'
      : '';

  // R-027：判据名走 registry 查询，不再硬编码中文名（P015 改名/退休自动跟随）。
  final p015 = syndromeNameOf('P015') ?? 'P015';
  return '## 时序矛盾观察（F05 补充）\n\n'
      '以下是作品中已记录的人物属性前后不一致（同属性不同值，按出现章节标注）。'
      '若这些矛盾确属事实性错误（而非角色刻意隐瞒或剧情转折），请结合 P015「$p015」'
      '的判断原则提示学员，温和指出矛盾位置与前后差异（只定位，不代改正文）。\n\n'
      '${budgeted.kept.join('\n')}$notice';
}

/// 因果链断裂观察上下文（批次67 B62j，A6 第二迭代 F07，挂 P017/P014 补充）
///
/// 输入 event_causality_detector 输出的观察项（关键事件缺前因，带章节维度）。
/// 无观察项 → 返回 null（调用方不注入，零 token 成本）。
/// 注入措辞遵循 A1 约束：只定位不代改、温和提问、软引导非硬拦截。
String? buildCausalityBreakContext(
  List<CausalityBreakObservation> observations,
) {
  if (observations.isEmpty) return null;

  // S2（R3/R4）：两级预算接入（与 F05/F05 设定侧同型，见构建器顶部注释）。
  final budgeted = ObservationBudget.apply(
    observations
        .map((o) => '- ${o.description}${_excerptSuffix(o.excerpt)}')
        .toList(),
    section: '因果链断裂观察',
  );
  if (budgeted.kept.isEmpty) return null;
  final notice = budgeted.dropped > 0
      ? '\n\n${ObservationBudget.truncationNotice(budgeted.dropped)}'
      : '';

  // R-027：判据名走 registry 查询，不再硬编码中文名。
  final p017 = syndromeNameOf('P017') ?? 'P017';
  final p014 = syndromeNameOf('P014') ?? 'P014';
  return '## 因果链断裂观察（F07 补充）\n\n'
      '以下是作品中已记录的关键事件（决定/转折/突发类）缺少触发事件（因果前驱缺失）。'
      '若确属「突然发生」而读者无法理解动机（而非有意留白或后续章节揭示），请结合 P017「$p017」'
      '/ P014「$p014」的判断原则提示学员，温和指出事件位置与缺位的前因（只定位，不代改正文）。\n\n'
      '${budgeted.kept.join('\n')}$notice';
}

/// 情节闭环观察上下文（批次67 B62j，A6 第二迭代 F11，挂 P012/P012 补充）
///
/// 输入 subplot_closure_detector 输出的观察项（引入多章未回收的支线）。
/// 无观察项 → 返回 null（调用方不注入，零 token 成本）。
/// 注入措辞遵循 A1 约束：只定位不代改、温和提问、软引导非硬拦截。
String? buildSubplotClosureContext(
  List<UnclosedSubplotObservation> observations,
) {
  if (observations.isEmpty) return null;

  // S2（R3/R4）：两级预算接入；summary 的 N 仍基于**全部**观察数
  // （含被裁的——被裁部分由截断提示明示，两处数字语义互补）。
  final budgeted = ObservationBudget.apply(
    observations
        .map((o) => '- ${o.description}${_excerptSuffix(o.excerpt)}')
        .toList(),
    section: '情节闭环观察',
  );
  if (budgeted.kept.isEmpty) return null;
  final summary = observations.length >= 2
      ? '\n\n共 ${observations.length} 条支线收束滞后。'
      : '';
  final notice = budgeted.dropped > 0
      ? '\n\n${ObservationBudget.truncationNotice(budgeted.dropped)}'
      : '';

  // R-027：判据名走 registry 查询，不再硬编码中文名。
  final p012 = syndromeNameOf('P012') ?? 'P012';
  return '## 情节闭环观察（F11 补充）\n\n'
      '以下是作品中已引入多章但至今未回收的支线。若这些支线并非有意留待后续收束，'
      '请结合 P012「$p012」的判断原则提示学员，'
      '温和指出各支线的引入位置与未回收现状（只定位，不代改正文）。\n\n'
      '${budgeted.kept.join('\n')}$summary$notice';
}

/// 基础文法观察上下文（批次70 F12，挂 P018 重复用词/基础语病 补充）
///
/// 输入 grammar_lexical_detector 输出的观察项（相邻重复字/连续标点/
/// 句首重复/高频词密度，带原文证据）。
/// 无观察项 → 返回 null（调用方不注入，零 token 成本）。
/// 注入措辞遵循 A1 约束：只定位不代改、温和提问、软引导非硬拦截。
String? buildGrammarLexicalContext(List<GrammarLexicalIssue> issues) {
  if (issues.isEmpty) return null;

  final lines = issues
      .map((o) => '- ${o.description}：「${o.evidence}」')
      .join('\n');

  // R-027：判据名走 registry 查询，不再硬编码中文名。
  final p018 = syndromeNameOf('P018') ?? 'P018';
  return '## 基础文法观察（F12 补充）\n\n'
      '以下是文本中检出的重复用词 / 基础文法问题（纯规则精确匹配，可能包含刻意修辞，'
      '请结合 P018「$p018」的判断原则甄别）。'
      '若确属语病（而非刻意排比/口语习惯），温和指出位置与原文片段（只定位，不代改正文）。\n\n'
      '$lines';
}

/// 对话标签观察上下文（批次71 F02，挂 P009 对话疲劳症 增强补充）
///
/// 输入 dialogue_tag_detector 输出的观察项（同一修饰性对话标签重复，
/// 带原文证据）。无观察项 → 返回 null（调用方不注入，零 token 成本）。
/// 注入措辞遵循 A1 约束：只定位不代改、温和提问、软引导非硬拦截。
String? buildDialogueTagContext(List<DialogueTagIssue> issues) {
  if (issues.isEmpty) return null;

  final lines = issues
      .map((o) => '- ${o.description}：「${o.evidence}」')
      .join('\n');

  // R-027：判据名走 registry 查询，不再硬编码中文名。
  final p009 = syndromeNameOf('P009') ?? 'P009';
  return '## 对话标签观察（F02 补充）\n\n'
      '以下是文本中重复出现的修饰性对话标签（纯规则精确匹配，'
      '可能属于刻意修辞或人物特征，请结合 P009「$p009」的判断原则甄别）。'
      '若确属标签过度（而非低声密语场景的功能性需要 / 人物固定的口头式说话方式），'
      '温和指出位置与原文片段，提示可尝试用动作/表情替代标签（只定位，不代改正文）。\n\n'
      '$lines';
}

// ─── 引用内容上下文 ───────────────────────────────────────────

/// 引用项（buildReferencesContext 的输入）
class ReferenceItem {
  final String refType; // 'manuscript' | 'chapter' | 'file'
  final String refId;
  final String title;
  final int isPrimary; // 0 | 1
  final String? manuscriptId;

  /// A-3：选段锚点 JSON（如 {"chapterId":"ch-1","startPara":0,"endPara":1}），chapter  引用专用
  final String? excerptRange;

  const ReferenceItem({
    required this.refType,
    required this.refId,
    required this.title,
    required this.isPrimary,
    this.manuscriptId,
    this.excerptRange,
  });
}

/// A-3：解析段落锚点 JSON（{"chapterId":..,"startPara":..,"endPara":..}），非法返回 null。
/// 旧版 {"start","end"} 字符偏移格式已废弃，返回 null（安全降级）。
ParagraphAnchor? parseParagraphAnchor(String? json) {
  if (json == null || json.isEmpty) return null;
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map<String, dynamic>) return null;
    final chapterId = decoded['chapterId'];
    final start = decoded['startPara'];
    final end = decoded['endPara'];
    if (chapterId is! String || start is! num || end is! num) return null;
    if (start < 0 || end < start) return null;
    return ParagraphAnchor(chapterId, start.toInt(), end.toInt());
  } catch (e, st) {
    logDecodeFailure(field: 'paragraphAnchor', error: e, stack: st);
    return null;
  }
}

/// A-3：按段落锚点截取窗口（段落以 `\n` 分段）。越界自动 clamp；
/// startPara 超出段落数 → 回退整段内容（安全降级）。
String extractParagraphWindow(String content, int startPara, int endPara) {
  if (content.isEmpty) return content;
  final paras = content.split('\n');
  if (paras.isEmpty) return content;
  if (startPara >= paras.length) return content;
  final s = startPara.clamp(0, paras.length - 1);
  final e = endPara.clamp(s, paras.length - 1);
  return paras.sublist(s, e + 1).join('\n');
}

/// 素材能力实现（选项 B 依赖倒置）
///
/// 委托到既有纯函数 formatAttachedFilesContext / parseParagraphAnchor /
/// extractParagraphWindow，自身无状态；UI 经 MaterialCapability 消费。

/// 顶层实现别名：供 MaterialCapabilityImpl 委托，避免同名实例方法自递归
///（Dart 方法体内同名标识符优先解析为实例成员）。见 2026-08-19 修复。
ParagraphAnchor? _parseParagraphAnchorImpl(String? json) =>
    parseParagraphAnchor(json);

String _extractParagraphWindowImpl(
  String content,
  int startPara,
  int endPara,
) => extractParagraphWindow(content, startPara, endPara);

class MaterialCapabilityImpl implements MaterialCapability {
  const MaterialCapabilityImpl();

  @override
  String? formatAttachedFiles(List<AttachedFileInfo> files) =>
      formatAttachedFilesContext(files);

  @override
  ParagraphAnchor? parseParagraphAnchor(String? excerptRangeJson) =>
      _parseParagraphAnchorImpl(excerptRangeJson);

  @override
  String extractParagraphWindow(String content, int startPara, int endPara) =>
      _extractParagraphWindowImpl(content, startPara, endPara);
}

/// 引用内容解析后的详情（manuscript 类型需要聚合章节信息）
class ManuscriptDetail {
  final String genre;
  final String? description;
  final List<ChapterBrief> chapters;

  const ManuscriptDetail({
    required this.genre,
    required this.description,
    required this.chapters,
  });
}

class ChapterBrief {
  final String id;
  final String title;
  final int wordCount;
  final int sortOrder;
  final String content;

  const ChapterBrief({
    required this.id,
    required this.title,
    required this.wordCount,
    required this.sortOrder,
    required this.content,
  });
}

/// 卷详情（方案2b：卷引用注入的结构信息——卷名 + 卷内章节清单）
class VolumeDetail {
  final String title;
  final String manuscriptTitle;
  final List<ChapterBrief> chapters;

  const VolumeDetail({
    required this.title,
    required this.manuscriptTitle,
    required this.chapters,
  });
}

/// 构建引用内容上下文（注入 system prompt）
///
/// 真源：yuesheng-android/src/services/chat-context-builder.ts L221-338
///
/// 输入：
///   refs: 该会话的所有引用项（listReferencesOfSession 返回值）
///   resolvers: 引用内容解析器（注入式依赖，避免在纯函数里直接调用 DAO）
///
/// 简化项（与 RN 原版偏差）：
///   - resolvers.fileResolver 直接返回 AttachedFileRow（合并 getAttachedFile 到一条路径）
///   - resolvers.manuscriptResolver 返回聚合后的 _ManuscriptDetail（包含章节列表）
///   - 没用 `__DEV__` 日志（Flutter 无对应宏）
String buildReferencesContext(
  List<ReferenceItem> refs, {
  required ReferenceResolvers resolvers,
}) {
  if (refs.isEmpty) return '';

  final (primary: primaryBudget, secondary: secondaryBudget) =
      _allocateReferencesBudget(refs);
  final parts = <String>[];
  _appendReferencesHeader(parts);

  for (final ref in refs) {
    final budget = ref.isPrimary == 1 ? primaryBudget : secondaryBudget;
    if (ref.refType == 'file') {
      _appendFileReference(parts, ref, budget, resolvers);
    } else if (ref.refType == 'chapter') {
      _appendChapterReference(parts, ref, budget, resolvers);
    } else if (ref.refType == 'manuscript') {
      _appendManuscriptReference(parts, ref, budget, resolvers);
    } else if (ref.refType == 'volume') {
      _appendVolumeReference(parts, ref, budget, resolvers);
    }
  }

  return parts.join('\n');
}

/// 主/次引用预算分配（R-019 拆出：buildReferencesContext）。
({int primary, int secondary}) _allocateReferencesBudget(
  List<ReferenceItem> refs,
) {
  final totalBudget = ContextBudget.totalBudget;
  final primaryRefs = refs.where((r) => r.isPrimary == 1).toList();
  final secondaryRefs = refs.where((r) => r.isPrimary != 1).toList();
  final secondaryDenom = secondaryRefs.isNotEmpty ? secondaryRefs.length : 1;
  if (primaryRefs.isEmpty) {
    return (primary: 0, secondary: (totalBudget / secondaryDenom).floor());
  }
  return (
    primary: (totalBudget * ContextBudget.primaryRatio / primaryRefs.length)
        .floor(),
    secondary: (totalBudget * ContextBudget.secondaryRatio / secondaryDenom)
        .floor(),
  );
}

/// 引用段头部（R-019 拆出：buildReferencesContext）。
void _appendReferencesHeader(List<String> parts) {
  parts.add('## 内容位置判断');
  parts.add(
    '请先判断以下引用内容在原文中的位置（开头/中段/结尾/全局），然后仅对 position_sensitivity 匹配的症候进行诊断。',
  );
  parts.add('');
  parts.add('## 引用内容');
  parts.add('以下是用户当前引用的作品和章节内容。');
  parts.add('');
  parts.add('**优先级规则**：标注【主引用】的是用户主要希望分析的目标，请以主引用为核心分析对象；');
  parts.add('标注【次要引用】的仅作为辅助参考，用于理解上下文和写作风格，不应作为诊断的主要依据。');
  parts.add('如果预算不足以完整呈现内容，主引用的完整性优先于次要引用。');
  parts.add('');
}

/// 素材文件引用（R-019 拆出：buildReferencesContext）。
void _appendFileReference(
  List<String> parts,
  ReferenceItem ref,
  int budget,
  ReferenceResolvers resolvers,
) {
  final file = resolvers.fileResolver(ref.refId);
  if (file == null) return;
  // A-1 止血：素材不再走 50KB 独立预算，与章节引用共享同一档位 budget，
  // 消除「双预算体系 token 爆炸」。
  final content = file.content.length > budget
      ? '${file.content.substring(0, budget)}\n...(内容已截断，超过$budget字符)'
      : file.content;
  parts.add('### 【素材文件】${file.fileName}（${file.fileRole}）');
  parts.add('```');
  parts.add(content);
  parts.add('```');
  parts.add('');
}

/// 章节引用（A-3 段落锚点优先）（R-019 拆出：buildReferencesContext）。
void _appendChapterReference(
  List<String> parts,
  ReferenceItem ref,
  int budget,
  ReferenceResolvers resolvers,
) {
  final chapter = resolvers.chapterResolver(ref.refId);
  if (chapter == null) return;
  final tag = ref.isPrimary == 1 ? '【主引用】' : '【次要引用】';
  parts.add('### $tag 章节：${ref.title}（${chapter.wordCount}字）');
  // A-3：主引用带段落锚点 → 优先展开锚点窗口（替代整章）；无锚点则全章截断
  final anchor = parseParagraphAnchor(ref.excerptRange);
  if (ref.isPrimary == 1 && anchor != null && anchor.chapterId == ref.refId) {
    parts.add('【选段诊断】以下为主引用章节中的选中片段（段落锚点截取）');
    parts.add('```');
    parts.add(
      extractParagraphWindow(chapter.content, anchor.startPara, anchor.endPara),
    );
    parts.add('```');
    parts.add('');
  } else {
    parts.add('【位置提示】请根据内容判断这是原文章节的开头/中段/结尾');
    parts.add('```');
    parts.add(smartTruncate(chapter.content, budget));
    parts.add('```');
    parts.add('');
  }
}

/// 卷引用（方案2b：注入卷结构信息——卷名 + 章节清单，不注入正文；
/// AI 需要具体内容时按章节名再引用单章）。
void _appendVolumeReference(
  List<String> parts,
  ReferenceItem ref,
  int budget,
  ReferenceResolvers resolvers,
) {
  final volume = resolvers.volumeResolver?.call(ref.refId);
  if (volume == null) return;
  final tag = ref.isPrimary == 1 ? '【主引用】' : '【次要引用】';
  final totalWords = volume.chapters.fold<int>(
    0,
    (sum, ch) => sum + ch.wordCount,
  );
  parts.add('### $tag 卷：${volume.manuscriptTitle} · ${volume.title}');
  parts.add('- 所属作品：${volume.manuscriptTitle}');
  parts.add('- 卷内章节数：${volume.chapters.length}');
  parts.add('- 总字数：$totalWords');
  if (volume.chapters.isNotEmpty) {
    parts.add('- 卷内章节：');
    for (final ch in volume.chapters) {
      parts.add('  ${ch.sortOrder}. ${ch.title}（${ch.wordCount}字）');
    }
  }
  parts.add('【位置提示】本卷为作品的一部分，如需具体内容请引用对应章节');
  parts.add('');
}

/// 整部作品引用（目录 + 预览章节）（R-019 拆出：buildReferencesContext）。
void _appendManuscriptReference(
  List<String> parts,
  ReferenceItem ref,
  int budget,
  ReferenceResolvers resolvers,
) {
  final detail = resolvers.manuscriptResolver(ref.refId);
  if (detail == null) return;
  final tag = ref.isPrimary == 1 ? '【主引用】' : '【次要引用】';
  final metaLines = _buildManuscriptMetaLines(ref, detail, tag, budget);
  parts.addAll(metaLines);
}

/// 作品元信息 + 预览章节（R-019 拆出：_appendManuscriptReference）。
List<String> _buildManuscriptMetaLines(
  ReferenceItem ref,
  ManuscriptDetail detail,
  String tag,
  int budget,
) {
  final totalWords = detail.chapters.fold<int>(
    0,
    (sum, ch) => sum + ch.wordCount,
  );

  final metaLines = <String>[];
  metaLines.add('### $tag 作品：${ref.title}');
  metaLines.add('- 类型：${detail.genre.isEmpty ? "未指定" : detail.genre}');
  metaLines.add('- 章节数：${detail.chapters.length}');
  metaLines.add('- 总字数：$totalWords');
  if (detail.description != null && detail.description!.isNotEmpty) {
    metaLines.add('- 简介：${detail.description}');
  }
  metaLines.add('');
  metaLines.add('**目录概览：**');
  for (final ch in detail.chapters) {
    metaLines.add('  ${ch.sortOrder}. ${ch.title}（${ch.wordCount}字）');
  }
  metaLines.add('');
  metaLines.add('【位置提示】以下预览章节可能位于作品的不同位置，请根据内容判断每段的位置');

  final metaLength = metaLines.join('\n').length;
  final previewBudget = budget - metaLength;
  final previewCount =
      detail.chapters.length < ContextBudget.manuscriptPreviewChapterCount
      ? detail.chapters.length
      : ContextBudget.manuscriptPreviewChapterCount;
  if (previewCount > 0 && previewBudget > ContextBudget.minPreviewBudget) {
    final chBudget = (previewBudget / previewCount).floor();
    for (int i = 0; i < previewCount; i++) {
      final ch = detail.chapters[i];
      metaLines.add('#### ${ch.title}');
      metaLines.add('```');
      metaLines.add(smartTruncate(ch.content, chBudget));
      metaLines.add('```');
      metaLines.add('');
    }
  }
  return metaLines;
}

/// 引用内容解析器（依赖注入，避免纯函数直接调 DAO）
class ReferenceResolvers {
  final AttachedFileRow? Function(String fileId) fileResolver;
  final ChapterBrief? Function(String chapterId) chapterResolver;
  final ManuscriptDetail? Function(String manuscriptId) manuscriptResolver;
  final VolumeDetail? Function(String volumeId)? volumeResolver;

  const ReferenceResolvers({
    required this.fileResolver,
    required this.chapterResolver,
    required this.manuscriptResolver,
    this.volumeResolver,
  });
}

/// 「其他」开放容器（设定资料库第二批）：勾选参与诊断的条目注入纯函数。
///
/// 输入为 (category, name, description) record 列表（零 drift 依赖，单测友好）。
/// 克制预算：每条正文截断 120 字；最多 5 条；超限追加截断提示。空输入返回 null。
const int kParticipatingSettingMaxEntries = 5;
const int kParticipatingSettingExcerptMaxChars = 120;

String? buildParticipatingSettingsContext(
  List<({String category, String name, String description})> entries,
) {
  if (entries.isEmpty) return null;
  final kept = entries.take(kParticipatingSettingMaxEntries).toList();
  final dropped = entries.length - kept.length;
  final lines = kept
      .map((e) {
        final body = e.description.isEmpty
            ? '（未填写正文）'
            : _truncateExcerpt(
                e.description,
                kParticipatingSettingExcerptMaxChars,
              );
        final tag = e.category.trim().isEmpty ? '未分类' : e.category.trim();
        return '- 类别「$tag」· ${e.name}：$body';
      })
      .join('\n');
  final notice = dropped > 0 ? '\n\n（另有 $dropped 条勾选条目未注入，避免上下文膨胀）' : '';
  return '【作品自定义设定（用户勾选参与诊断）】\n'
      '以下为学员主动勾选的自定义设定（武器 / 规则 / 组织等）。'
      '仅作背景参考，勿直接替学员修改正文。\n\n$lines$notice';
}
