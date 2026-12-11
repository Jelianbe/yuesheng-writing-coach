// drift 表定义 · tables_facts（结构债 `T-20261209-05` C1-2 从 tables.dart 按域拆出，纯位移）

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
