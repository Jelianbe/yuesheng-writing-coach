// drift 表定义 · tables_setting（结构债 `T-20261209-05` C1-2 从 tables.dart 按域拆出，纯位移）

import 'package:drift/drift.dart';
import 'tables_manuscript.dart';

/// 条目互链（设定资料库·Codex 式互链第一批，schema v36）。
///
/// 四类设定实体（character / world / outline / setting）之间的跨实体引用。
/// - **方向性**：link(A→B) 与 link(B→A) 是两行——用户自定义方向与关系名；
///   详情页展示「涉及本实体的全部互链」（出链 + 入链）
/// - **软引用**：source_id / target_id 跨表无 FK（类型由 kind 决定），
///   目标行被删后展示容错（「已删除的条目」不可点）
/// - **本批不参与诊断注入**：仅管理 / 展示 / 详情页互跳（克制清单转正）
/// - UNIQUE 防重复互链（幂等 create）
@DataClassName('SettingLink')
class SettingLinks extends Table {
  @override
  String get tableName => 'setting_link';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get sourceKind =>
      text()(); // character | world | outline | setting
  TextColumn get sourceId => text()();
  TextColumn get targetKind => text()();
  TextColumn get targetId => text()();
  TextColumn get label =>
      text().withDefault(const Constant(''))(); // 可选关系名（如「所属世界」）
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {manuscriptId, sourceKind, sourceId, targetKind, targetId},
  ];
}

/// 「其他」开放容器（设定资料库第二批）：用户自建类别 + 勾选参与诊断。
///
/// 武器 / 规则怪谈 / 组织等非角色、非世界观的自由设定。类别为自由字符串
/// （无独立类别表），默认不注入诊断，逐条勾选 participate 后才进上下文。
/// 刻意**不做** assertions 列：AI 抽取冻结（E1-b-3 裁定同源），无矛盾检测判据。
class SettingEntries extends Table {
  @override
  String get tableName => 'setting_entry';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get category =>
      text().withDefault(const Constant(''))(); // 用户自建类别标签
  TextColumn get name => text()();
  TextColumn get description =>
      text().withDefault(const Constant(''))(); // 自由正文（用户主权区，无 AI 写入）
  BoolColumn get participate =>
      boolean().withDefault(const Constant(false))(); // 勾选参与诊断
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {manuscriptId, name},
  ];
}

/// 条目标签（设定资料库·标签批次，v37）：Codex 式自由多标签。
///
/// 覆盖 character / world / setting（「其他」）三类实体，多对多自由字符串
/// （无独立标签表）。与 category 的关系：category 是「其他」的单值类别且
/// **参与诊断**（AI 上下文）；tag 是管理性自由多标签，**不参与诊断注入**
/// （克制清单）。outline 不纳入（大纲实体无直接写入路径，AI 沉淀）。
///
/// - 幂等：UNIQUE(manuscript_id, entity_kind, entity_id, tag)，addTag 先查后插
/// - 软引用：entity_id 跨表无 FK（类型由 entity_kind 决定），与 setting_link 同构
/// - 本批不做全稿标签聚合/筛选（后续批）
@DataClassName('SettingTag')
class SettingTags extends Table {
  @override
  String get tableName => 'setting_tag';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get entityKind => text()(); // character | world | setting
  TextColumn get entityId => text()();
  TextColumn get tag => text()();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {manuscriptId, entityKind, entityId, tag},
  ];
}

/// ============================================================
/// 20. record_entry — 记录条目事件表（ADR-C143 书籍资料库 · 批A，v44）
///
/// 提议式留痕（裁定①：自动留痕降级为「AI/作者显式提议 → 作者裁决」）。
/// 复用 character_fact 既有状态机 pending→kept/rejected（character_types）。
///
/// R-009 / 摘录纪律：
///   - excerpt = 原文整句/整段**原样搬运**，本系统只加 created_at 时间戳 +
///     message_id 来源指针，**不做 LLM 改写/缩写/提炼**，不打业务定性标签
///     （定性权归作者）。
///   - manuscript_id / session_id / message_id 全为**软引用**（无外键）：
///     messages 有 ON DELETE CASCADE，只存 messageId 会悬空 ⇒ excerpt
///     冗余快照保回溯。删稿不级联删留痕（「不认识的东西不销毁」）。
///
/// 本批不进诊断注入链（未确认记录 ≠ 教学诊断依据，ADR-C143 §1.6）。
/// ============================================================
@DataClassName('RecordEntry')
class RecordEntries extends Table {
  @override
  String get tableName => 'record_entry';

  TextColumn get id => text()();

  /// 作品 id（软引用，无外键）
  TextColumn get manuscriptId => text()();

  /// 会话 id（软引用；无会话上下文记 ''）
  TextColumn get sessionId => text().withDefault(const Constant(''))();

  /// 来源消息 id（软引用，可空；级联删后由 excerpt 快照回溯）
  TextColumn get messageId => text().nullable()();

  /// 原文摘录（整句/整段原样搬运，禁改写）
  TextColumn get excerpt => text().withDefault(const Constant(''))();

  /// C147：作者意图归入位置（'' = 未定 / 'character' 人设 / 'outline' 大纲 /
  /// 'world' 世界观）。仅作者在确认卡里自选，AI 不替作者定性（R-009）；
  /// 不进诊断注入链。
  TextColumn get targetSection => text().withDefault(const Constant(''))();

  /// 裁决态：pending（提议待裁）| kept（作者确认留档）| rejected（作者拒绝）
  TextColumn get status => text()
      .withDefault(const Constant('pending'))
      .check(status.isIn(const ['pending', 'kept', 'rejected']))();

  /// 裁决时间（确认/拒绝时写；pending 期为 null）
  IntColumn get decidedAt => integer().nullable()();

  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 21. material_entry — 资料条目事件表（ADR-C143 书籍资料库 · 批C，v44）
///
/// 外部参考资料（网页/书目原文），与作者自整理的 setting_entry 视觉上分开、
/// **永不自动升格 canon**（裁定④⑤）。
///
/// R-009 / 口径：
///   - 默认**存原文不提炼**（original_text 原样存）；「关键片段」= key_snippet
///     **原样截取** + anchor 原网页锚点，不生成摘要句。
///   - summary 列**仅作者主动点按钮（on-demand）才写**，默认 null——
///     不后台自动总结。
///   - source_credibility 默认 'unknown'，AI **不评级**（评级 = 替作者判断
///     来源靠不靠谱，踩 R-009）；只展示 source_name（域名/来源名）。
///   - 去重 UNIQUE(manuscript_id, url)；语义去重默认不做。
///     url 可空：无链接的粘贴原文允许多行（SQLite UNIQUE 视 NULL 互不相同）。
///   - manuscript_id 软引用（无外键），同 record_entry。
///
/// 本批不进诊断注入链（资料库默认不进诊断 prompt）。
/// ============================================================
@DataClassName('MaterialEntry')
class MaterialEntries extends Table {
  @override
  String get tableName => 'material_entry';

  TextColumn get id => text()();

  /// 作品 id（软引用，无外键）
  TextColumn get manuscriptId => text()();

  /// 来源 URL（UNIQUE(manuscript_id, url) 去重；可空 = 粘贴原文无链接）
  TextColumn get url => text().nullable()();

  /// 来源名/域名（只展示域名/来源名）
  TextColumn get sourceName => text().withDefault(const Constant(''))();

  /// 来源可信度：默认 unknown；AI 永不评级
  TextColumn get sourceCredibility =>
      text().withDefault(const Constant('unknown'))();

  /// 原文（默认存原文不提炼）
  TextColumn get originalText => text().withDefault(const Constant(''))();

  /// 关键片段 = 原样截取（非 AI 摘要句）
  TextColumn get keySnippet => text().withDefault(const Constant(''))();

  /// 原网页锚点（可定位；可空）
  TextColumn get anchor => text().nullable()();

  /// AI 摘要：仅 on-demand 按钮生成；默认 null（不自动总结）
  TextColumn get summary => text().nullable()();

  /// 裁决态：pending | kept | rejected（同 record_entry 状态机）
  TextColumn get status => text()
      .withDefault(const Constant('pending'))
      .check(status.isIn(const ['pending', 'kept', 'rejected']))();

  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {manuscriptId, url},
  ];
}

/// ============================================================
/// 22. reflection_question — 对话思考题回收（E-8 · v47）
///
/// 从 AI 教练对话回复中提取的反思性问题，在成长页以间隔重复方式回顾。
/// 提取策略：assistant 消息中以问号结尾、且含引导反思语气的句子。
/// ============================================================
@DataClassName('ReflectionQuestion')
class ReflectionQuestions extends Table {
  @override
  String get tableName => 'reflection_question';

  TextColumn get id => text()();
  TextColumn get sessionId => text()();
  TextColumn get messageId => text().nullable()();
  TextColumn get question => text()();
  TextColumn get syndromeId => text().nullable()();
  TextColumn get status => text()
      .withDefault(const Constant('pending'))
      .check(status.isIn(const ['pending', 'reviewed', 'dismissed']))();
  IntColumn get nextReviewAt => integer().nullable()();
  IntColumn get reviewCount => integer().withDefault(const Constant(0))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
