// ─────────────────────────────────────────────────────────────
// drift 表定义 · setting 域
//
// 从 `tables.dart` 按域拆出（结构债 `T-20261209-05` C1-2）：`tables.dart` 只留
// 一个 barrel `export`，全仓既有 import 点与 drift 代码生成输入不变。
// 纯位移：表名/列名/默认值/索引/块内顺序一字未改；跨域外键按「下行依赖」
// （manuscript ← session ← diagnosis，setting ← manuscript）显式 import，
// 不构成循环（门禁 3）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';
import 'tables_manuscript.dart';

/// ============================================================
/// 15. character_fact — 人物知识结构（A6 首步，批次66 B62i）
/// 作品级（manuscript_id 维度），TKG 时间维度节点
/// 断言带章节/时间双维度（区别于 KV 的根本）
/// ============================================================
@DataClassName('CharacterFact')
class CharacterFacts extends Table {
  @override
  String get tableName => 'character_fact';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  IntColumn get firstSeenChapter => integer().nullable()(); // 首次出现章节序号
  IntColumn get firstSeenAt => integer().nullable()(); // 首次出现时间（unix 秒）
  TextColumn get assertions =>
      text().withDefault(const Constant('[]'))(); // JSON CharacterAssertion[]
  TextColumn get description => text().withDefault(
    const Constant(''),
  )(); // 设定资料库第四批：条目正文（用户自由写作；AI 抽取的 KV 断言仍走 assertions）
  TextColumn get aliases =>
      text().withDefault(const Constant('[]'))(); // C78 D-1：并入主角色的源名归档
  TextColumn get status =>
      text().withDefault(const Constant('active'))(); // C78：active | merged
  IntColumn get pinned =>
      integer().withDefault(const Constant(0))(); // v35：用户钉选（L2 退化层名片）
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

/// ============================================================
/// 16. event_fact — 事件知识节点（A6 第二迭代，批次67 B62j F07）
/// 作品级（manuscript_id 维度），TKG 时间维度节点
/// 事件带章节 + 因果边（cause/effect），供「因果链断裂」检测
/// ============================================================
@DataClassName('EventFact')
class EventFacts extends Table {
  @override
  String get tableName => 'event_fact';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()(); // 事件名（如「阿禾决定去金陵」）
  IntColumn get chapter => integer().nullable()(); // 发生章节序号
  // N12-F3b / ADR-C96：事件所属章节的**身份键**（chapters.sort_order，0 基）。
  // 与上一列**物理分开**：`chapter` 保留 AI 原值（标称号，R1′ 不篡改），身份另存
  // 于此。存量行为 NULL ⇒ 读取侧走 `CharacterAssertion.chapterIdentity` 式回退。
  IntColumn get chapterSortOrder => integer().nullable()();
  TextColumn get eventType => text()(); // 事件类型（决定/转折/突发/冲突/日常）
  TextColumn get causeEventId => text().nullable()(); // 因果前驱事件 id（可空）
  TextColumn get effectEventId => text().nullable()(); // 因果后继事件 id（可空）
  TextColumn get participants =>
      text().withDefault(const Constant('[]'))(); // 参与人物列表 JSON
  TextColumn get description =>
      text().withDefault(const Constant(''))(); // 一句话描述
  IntColumn get stale =>
      integer().withDefault(const Constant(0))(); // C78 D-8：事件行级 stale
  TextColumn get chapterHash => text().nullable()(); // C78 D-6：抽取时章节指纹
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

/// ============================================================
/// 17. subplot_fact — 支线/子线节点（A6 第二迭代，批次67 B62j F11）
/// 作品级（manuscript_id 维度），TKG 时间维度节点
/// 支线带引入章节 + 回收章节，供「情节闭环」检测
/// ============================================================
@DataClassName('SubplotFact')
class SubplotFacts extends Table {
  @override
  String get tableName => 'subplot_fact';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()(); // 支线名（如「钥匙的秘密」）
  IntColumn get introducedChapter => integer().nullable()(); // 引入章节序号
  IntColumn get resolvedChapter => integer().nullable()(); // 回收章节序号（null=未回收）
  // N12-F3b / ADR-C96：两列的**身份键**（chapters.sort_order，0 基），与上两列并列。
  // 为什么必须有它：`subplot_closure_detector` 拿 `currentChapter`（**恒身份**）与
  // `introducedChapter` 做减法判阈值，而后者一列两基号（AI 值 / 缺字段时退回身份）
  // ⇒ 相减无意义。身份落地后判据才有单一基线。
  IntColumn get introducedChapterSortOrder => integer().nullable()();
  IntColumn get resolvedChapterSortOrder => integer().nullable()();
  IntColumn get resolvedAt => integer().nullable()(); // 回收时间（unix 秒）
  TextColumn get description =>
      text().withDefault(const Constant(''))(); // 一句话描述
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

/// ============================================================
/// 18. outline_entity — 大纲实体（批次72 大纲层）
/// 作品级（manuscript_id 维度），AI 自主提取的实体（人物/设定/情节梗概）
/// 实体带规范名 + 别名表，status 分 pending/active/rejected（用户确认态）
/// 别名交集匹配 + matched_entity_id 双通道，防同实体重复入库
/// ============================================================
@DataClassName('OutlineEntity')
class OutlineEntities extends Table {
  @override
  String get tableName => 'outline_entity';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get entityType => text()(); // character | setting | plot
  TextColumn get entityKey => text()(); // 规范名（如「王建国」）
  TextColumn get aliases =>
      text().withDefault(const Constant('[]'))(); // 别名表 JSON string[]
  TextColumn get status => text().withDefault(
    const Constant('pending'),
  )(); // pending | active | rejected
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {manuscriptId, entityKey},
  ];
}

/// ============================================================
/// 19. outline_impression — 大纲印象（批次72 大纲层）
/// 单条梗概片段，挂在实体下，来源章节可追溯
/// conflict_with 标记与另一条印象的矛盾关系（用户裁决）
/// UNIQUE(entity_id, impression) 防同实体同文本重复入库
/// ============================================================
@DataClassName('OutlineImpression')
class OutlineImpressions extends Table {
  @override
  String get tableName => 'outline_impression';

  TextColumn get id => text()();
  TextColumn get entityId =>
      text().references(OutlineEntities, #id, onDelete: KeyAction.cascade)();
  TextColumn get impression => text()(); // 单条印象/梗概片段
  TextColumn get sourceChapterId => text().nullable()(); // 来源章节 id
  IntColumn get sourceChapterNo => integer().nullable()(); // 来源章节序号
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get conflictWith => text().nullable()(); // 冲突的印象 id（待用户裁决）
  TextColumn get status => text().withDefault(
    const Constant('pending'),
  )(); // pending | active | rejected | superseded | expired
  //     ↑ B13 低风险对齐（2026-09-20）：`expired` 由 cleanupPendingImpressions
  //     写入（outline_repository 两处：超 7 天未确认 + 归档作品联动），读路径以
  //     `status='pending'` 排除 = 隐性退场终态，语义闭环。
  //     **无 DB CHECK 是 08-17 裁定的既定状态**（「夸大，勿当 P0 动刀」）——
  //     补 CHECK 属 schema 变更，需重建迁移 + ADR，非注释级对齐，勿顺手做。
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {entityId, impression},
  ];
}

/// ============================================================
/// 22. world_fact — 世界观设定条目（书籍级成长叙事 · 批次 E1，v31）
/// 作品级（manuscript_id 维度）
///
/// 与 character_fact **同构**：一行 = 一个设定主题（name），行内 assertions
/// 是该主题的多条断言（attribute / value / chapter / chapterHash）。
/// 同构的收益：白拿 C78 批次2a 的 chapterHash 幽灵治理
/// （[FactStaleService]），无需为世界观重写一套 stale 机制。
///
/// ★ 判据**不复用** F05（方案 §4 E1 的关键技术判断）：世界观是「规则」，
///   天然带例外（「灵气稀薄」+「此地有灵脉」是层次感而非矛盾）。直接套
///   「同属性不同值 → 时序矛盾」会产出与幽灵事实同形态的**幽灵矛盾**，
///   故世界观判据须独立设计，不在此表层耦合。
///
/// status 取值 active | archived——与 character_fact 的 active | merged
/// **刻意不同**：世界观无同名合并场景（C78 §5.4 的合并源于同一角色被 AI
/// 用多名抽出），此列仅作归档槽位，值域按本表语义自定。
/// ============================================================
@DataClassName('WorldFact')
class WorldFacts extends Table {
  @override
  String get tableName => 'world_fact';

  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()(); // 设定主题名（如「灵气体系」）
  IntColumn get firstSeenChapter => integer().nullable()(); // 首次提出章节序号
  IntColumn get firstSeenAt => integer().nullable()(); // 首次提出时间（unix 秒）
  TextColumn get assertions =>
      text().withDefault(const Constant('[]'))(); // JSON CharacterAssertion[]
  TextColumn get description => text().withDefault(
    const Constant(''),
  )(); // 设定资料库第四批：条目正文（用户自由写作；AI 抽取的 KV 断言仍走 assertions）
  TextColumn get status =>
      text().withDefault(const Constant('active'))(); // active | archived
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
