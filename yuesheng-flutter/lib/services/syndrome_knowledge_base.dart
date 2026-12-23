// ─────────────────────────────────────────────────────────────
// L3 症候知识库 — 复刻 yuesheng-android/src/assets/skills/syndrome-diagnosis.ts
// 内容 100% 逐字保留（2026-08-08 批次 22 步骤② 搬运）
//   kSyndromeIndexContent  → L2 层 syndrome-diagnosis-index 索引
//   kSyndromeManualContent → L3 检索源（按症候 ID 提取完整定义）
// b9 批次28：表格行（索引表/类型速查/技法映射）与头部计数改从注册表派生，
//           渲染输出与手写逐字一致（四库一致性测试兜底）
// ─────────────────────────────────────────────────────────────

import 'syndrome_registry.dart';
import 'chunk_exception_guide_data.dart'; // buildChunkExceptionGuide（B1 零复制注入口）
import 'cooccurrence_adjudication_data.dart'; // D′ 共现裁决块（§4.1 ① 双馈）
import 'technique_knowledge_base.dart'; // techniqueNameOf
// 治理续批第二批（2026-10-20 · 路 α · R-027 批准）：S3 三判据 + 形态字段段的**唯一定义源**
// （与 merge 链同一常量 ⇒ 跨链判据逐字同一、零复制漂移）。
import 'intervention_value.dart'
    show kInterventionValueS3Criteria, kFormFieldCriteria;

// 治理续批 31-11 件①（R1 落点）：`kNonDiagnosableSyndromeIds` 的真源在叶子库
// `syndrome_registry.dart`。此处只把它接进本库出口，让 `diagnosis_flow_handler`
// 沿用既有 knowledge_base 的 `show` 子句取用 ⇒ **不新增 import 边**（R1 约束）。
export 'syndrome_registry.dart' show kNonDiagnosableSyndromeIds;

// ─── P3 数据分片（数据/逻辑分离；知识文本在 part 文件）───
part 'syndrome_kb_content.dart';
part 'syndrome_kb_content_manual_1.dart';
part 'syndrome_kb_content_manual_2.dart';
part 'syndrome_kb_content_manual_3.dart';
part 'syndrome_kb_content_manual_4.dart';
part 'syndrome_kb_content_manual_5.dart';
part 'syndrome_kb_content_manual_6.dart';

// ─── 注入面剔除：库常量保留行（R-027 铁律 5）────────────────────

/// 从 [content] 中剔除**不可诊断症候**的 v2 动作映射表行（注入期使用）。
///
/// 背景（`T-20261031-17` / F9）：`kNonDiagnosableSyndromeIds` 的成员已退出诊断
/// 注入面，但 `coaching-actions-v2` 的正文是**库常量**——`skills_training_p4.dart:257`
/// 直接吃 `kSyndromeRegistry.map(_v2ActionRow).join('\n')` 的插值结果。从常量里删行
/// 会打红 `four_libraries_consistency_test` 的 `#12`（库常量渲染行逐 ID 断言），
/// 故剔除**只发生在注入点**，库常量逐字节不动。
///
/// **判据是行形态 + 集合成员，不是 skillId 白名单**：只命中
/// `| <P###> <症名> | <A###> <动作名> | …` 形态（`_v2ActionRow` 的唯一渲染形，
/// `skill_registry.dart:190-200`）。下列同形异义行**不命中**：
///   - 训练索引 `| P031 | 题材边界感缺失 | …`（症名后紧跟竖线，第二列是症名）
///     ⇒ 31-11 §10 的训练索引边界保留；
///   - 症候手册技法映射 `| P031 题材边界感缺失 | T003 …`（第二列是技法）。
/// ⇒ 对不含该形态的内容是**恒等变换**（`split('\n')` / `join('\n')` 逐字节可逆），
/// 其余 skill 与 L1 面 Δ=0。
///
/// Δ：命中行整行删除，连同行尾 1 个 `\n`（不可诊断项不是末行）⇒ −41 码元 / −71 字节。
String excludeNonDiagnosableActionRows(String content) {
  if (kNonDiagnosableSyndromeIds.isEmpty) return content;
  if (!kNonDiagnosableSyndromeIds.any((id) => content.contains(id))) {
    return content;
  }
  final v2Row = RegExp(r'^\| (P\d{3}) [^|]+ \| A\d{3} ');
  return content
      .split('\n')
      .where((line) {
        final m = v2Row.firstMatch(line);
        return m == null || !kNonDiagnosableSyndromeIds.contains(m.group(1));
      })
      .join('\n');
}

/// 从完整手册中按症候 ID 提取单个症候的完整定义（复刻 RN extractSyndromeSection）
String _extractSyndromeSection(String raw, String id) {
  final pattern = RegExp('### $id ');
  final match = pattern.firstMatch(raw);
  if (match == null) return '';
  final startIdx = match.start;
  // 结束边界：下一个三级段（### P0XX）或二级段（## 章节标题），取更早者。
  // 修复：最后一个症候段（如 P025）之后若只有 `## ` 二级标题，旧逻辑会落到
  // 文件末尾，把手册尾部非症候内容（类型速查/诊断规范/重叠规则）一起吞进 L3 详情。
  final nextH3 = raw.indexOf('\n### ', startIdx + 1);
  final nextH2 = raw.indexOf('\n## ', startIdx + 1);
  var endIdx = raw.length;
  if (nextH3 != -1) endIdx = nextH3;
  if (nextH2 != -1 && nextH2 < endIdx) endIdx = nextH2;
  return raw.substring(startIdx, endIdx).trim();
}

/// L3 检索：获取指定症候的完整详细内容（复刻 RN getSyndromeContent）
String getSyndromeContent(List<String> syndromeIds) {
  final sections = syndromeIds
      .map((id) => _extractSyndromeSection(kSyndromeManualContent, id))
      .where((s) => s.isNotEmpty)
      .toList();
  if (sections.isEmpty) return '';
  const header =
      '## 活跃症候详细定义（系统注入，学员不可见）\n\n以下是你当前锁定诊断的症候的完整定义。请严格参照其中的判断原则、例外情况和诊断锚点进行后续诊断和训练。\n\n---\n\n';
  return header + sections.join('\n\n---\n\n');
}

/// W-17 首轮判据注入集：三巨头 + P018（T-20261017-02 批，2026-10-18 舰长
/// 「都修」：P018「误插结构助词」形态首轮零召回的根因 = 判据不在注入面。
/// 原三巨头 = W-18 实测 22-24/24 全勤误报源（设计批 2026-10-16 维度 1
/// 选项 A，舰长批准）。后续按实测增删只改本常量一处，装配机制不动。
const List<String> kFirstRoundCriteriaIds = ['P001', 'P002', 'P003', 'P018'];

/// P034 五条「不判」的逐字副本（真源：`syndrome_kb_content_manual_6.dart:387`）。
/// 仅首轮面注入；分块链已有 3/5 改写，不动（一次一变量）。
/// 同步牙：`first_round_p034_exemption_test.dart` 断言本常量是
/// `getSyndromeCriteriaSections(['P034'])` 的子串 ⇒ 手册改动会红。
const String _kFirstRoundP034Exemptions =
    'P034（代词指代不清/零回指过载）不判清单：\n\n'
    '- **以下不判指称过载**（原例外内化，对应"就近候选<2"阈值）：①同一小话题下的单主角行动链——连续零主语省略、就近候选恒为1；②对话轮内紧邻动作省略说话人——中文网文常态；③上句刚出现唯一专名、就近候选仅1个；④明确时间/场景连词引导的换域（"与此同时/另一边/而此时"）——其后零回指读者有重锚预期；⑤无人物候选竞争的并列环境句/写景流水句。';

/// W-17：按 ID 提取 L3 判据段**原文**（不带 [getSyndromeContent] 的
/// 「活跃症候详细定义」header —— 该句语义为「你当前锁定诊断的症候」，与
/// 首轮语境错位，等于把判据伪装成既定结论，有先入为主锚定风险；设计批
/// 文案策略 A1 案否决理由）。段体逐字不动（verbatim，不触 R-027）。
String getSyndromeCriteriaSections(List<String> syndromeIds) {
  final sections = syndromeIds
      .map((id) => _extractSyndromeSection(kSyndromeManualContent, id))
      .where((s) => s.isNotEmpty)
      .toList();
  return sections.join('\n\n---\n\n');
}

/// W-17 首轮判据块：已批一句 header（R-027 现场批复 2026-10-16，设计批 §三，
/// 逐字 = 批文）+ 注入集判据原文 verbatim。纯装配函数，供
/// prompt_assembly_service 在「diagnosis 模式且无活跃症候」时注入。
/// [disabledSyndromeIds] = 用户永久关闭的症候（R-009 用户主权：关了就不注入）。
String buildFirstRoundCriteriaBlock({
  Set<String> disabledSyndromeIds = const {},
}) {
  const header =
      '以下四条为高频症候的完整判据（判断原则与豁免条款在内）。'
      '首轮判定时逐条核对：命中各判据所列豁免/比例原则的形态不判；'
      '无判据支撑不得标 ID。';
  final ids = disabledSyndromeIds.isEmpty
      ? kFirstRoundCriteriaIds
      : kFirstRoundCriteriaIds
            .where((id) => !disabledSyndromeIds.contains(id))
            .toList();
  if (ids.isEmpty) return '';
  // R-009：用户永久关闭 P034 ⇒ 其「不判清单」也不注入（不提示一个被关的症候）。
  final exemptions = disabledSyndromeIds.contains('P034')
      ? ''
      : '\n\n$_kFirstRoundP034Exemptions';
  return '$header\n\n${getSyndromeCriteriaSections(ids)}$exemptions'
      '${_firstRoundExceptionGuide(disabledSyndromeIds)}'
      '${_firstRoundCooccurrenceBlock(disabledSyndromeIds)}';
}

/// 首轮面的例外注入口（B1 · `T-20261113-02`）：把分块链例外表**按同一真源**
/// 注进短链首轮面，消除「能报不能撤」的链差（报域 37 条中 26 条不可撤）。
///
/// ★ 零复制：直接读 `kChunkExceptionGuideLines`（`chunk_exception_guide_data.dart`
///   头注声明的唯一逐字真源）并通过 `buildChunkExceptionGuide` 装配 ⇒ 两链分叉
///   只能来自真源本身，**不可能来自副本漂移**（这是本批否决「手抄 25 行子表」的理由）。
/// ★ R-009 门控：用户永久关闭的症候，其例外行一并剔除（不提示一个被关的症候）。
String _firstRoundExceptionGuide(Set<String> disabled) {
  final lines = kChunkExceptionGuideLines.where((l) {
    final m = RegExp(r'^- (P\d{3})').firstMatch(l);
    return m == null || !disabled.contains(m.group(1));
  }).toList();
  final hasAny = lines.any((l) => l.startsWith('- P'));
  return hasAny ? '\n\n${buildChunkExceptionGuide(lines)}' : '';
}

/// D′ 共现裁决块首轮面注入口（§4.1 ① 双馈）：与分块链同读
/// `buildCooccurrenceAdjudicationBlock`（单一真源），零复制；空串不占位。
String _firstRoundCooccurrenceBlock(Set<String> disabled) {
  final block = buildCooccurrenceAdjudicationBlock(disabled: disabled);
  return block.isEmpty ? '' : '\n\n$block';
}

// ── b9 批次28：症候库表格行渲染（输出与手写逐字一致）──────────

/// 索引表「映射表」行：| ID | 关键词 | 一句话描述 |
String _syndromeIndexRow(SyndromeRecord s) =>
    '| ${s.id} | ${s.keyword} | ${s.oneLine} |';

/// 类型速查表行：| 类型 | ID 症候名(v1ActionName ?? name) | 核心问题 |
String _typeLookupRow(SyndromeRecord s) =>
    '| ${s.type.value} | ${s.id} ${s.v1ActionDisplayName} | ${s.typeLine} |';

/// 类型速查表：按类型分组（枚举声明序），组内按注册表 ID 升序，
/// 与手写表逐字一致（motivation → expressive → structural → commercial）。
/// 前置换行：前接 _syndromeManualBody6 的表头分隔行（无尾换行），
/// 缺此行首行（P007）会与分隔行粘连，导致类型速查行数少 1（测试 #12 曾捕获）。
String _typeLookupTable() {
  final buffer = StringBuffer();
  for (final t in SyndromeType.values) {
    for (final s in kSyndromeRegistry) {
      if (s.type == t) buffer.writeln(_typeLookupRow(s));
    }
  }
  return '\n${buffer.toString().trimRight()}';
}

/// 手册内嵌技法映射表行：| ID 症候名(shortName) | 首选技法 技法名 |
String _techniqueMapRow(SyndromeRecord s) {
  final t = s.techniques.first;
  return '| ${s.id} ${s.shortName} | $t ${techniqueNameOf(t) ?? ''} |';
}
