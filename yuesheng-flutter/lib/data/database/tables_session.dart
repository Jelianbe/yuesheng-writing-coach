// ─────────────────────────────────────────────────────────────
// drift 表定义 · session 域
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
/// 3. sessions — 会话
/// manuscript_id/chapter_id 是主引用冗余缓存（ON DELETE SET NULL）
/// ============================================================
@DataClassName('SessionRow')
class Sessions extends Table {
  TextColumn get id => text()();
  TextColumn get title => text().withDefault(const Constant('新建会话'))();
  TextColumn get preview => text().withDefault(const Constant(''))();
  TextColumn get manuscriptId => text().nullable().references(
    Manuscripts,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get chapterId => text().nullable().references(
    Chapters,
    #id,
    onDelete: KeyAction.setNull,
  )();
  TextColumn get diagnosisSummary =>
      text().withDefault(const Constant('{}'))(); // JSON
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  // v30：置顶标记（1=置顶，会话列表排最前）
  IntColumn get pinned => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 4. messages — 消息（+ v3 message_type）
/// ============================================================
@DataClassName('Message')
class Messages extends Table {
  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get role =>
      text().check(role.isIn(const ['user', 'assistant', 'system']))();
  TextColumn get content => text()();
  IntColumn get timestamp =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  TextColumn get messageType =>
      text().withDefault(const Constant('chat'))(); // v3 新增
  // v22 新增：本消息携带的 @ 引用快照（JSON 数组
  // [{refType, refId, manuscriptId, title}]），用于气泡底部引用徽章展示
  TextColumn get referencesJson => text().nullable()();
  // v49（ADR-0011）：断流标记 —— 流式回复缺 [DONE] 而结束时置 1。
  // 二值语义（0=正常 / 1=可能不完整），不用可空列以免引入无人消费的第三态。
  IntColumn get truncated => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 9. session_reference — 对话 ↔ 书/章/素材文件 多对多桥表
/// ref_type CHECK IN ('manuscript','chapter','file')
/// （批次7 D2：v21 重建表扩 CHECK 允许 file 作次引用；file 不可设主，
///  setPrimaryReference 已有 ArgumentError 防御）
/// ref_id 是软引用（跨类型，无外键）
/// ============================================================
@DataClassName('SessionReference')
class SessionReferences extends Table {
  @override
  String get tableName => 'session_reference';

  TextColumn get id => text()();
  TextColumn get sessionId =>
      text().references(Sessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get refType =>
      text().check(refType.isIn(const ['manuscript', 'chapter', 'file']))();
  TextColumn get refId => text()(); // 软引用
  IntColumn get isPrimary => integer()
      .withDefault(const Constant(0))
      .check(isPrimary.isIn(const [0, 1]))();
  TextColumn get excerptRange => text().nullable()(); // JSON {start,end}
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {sessionId, refType, refId},
  ];
}

/// ============================================================
/// 10. app_state — 应用级 key-value 存储
/// ============================================================
@DataClassName('AppStateEntry')
class AppStates extends Table {
  TextColumn get key => text()();
  TextColumn get value => text().withDefault(const Constant(''))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {key};

  @override
  String get tableName => 'app_state'; // 单数表名
}

/// ============================================================
/// 11. error_logs — 错误日志
/// ============================================================
@DataClassName('ErrorLog')
class ErrorLogs extends Table {
  TextColumn get id => text()();
  TextColumn get level => text()
      .withDefault(const Constant('error'))
      .check(level.isIn(const ['debug', 'info', 'warn', 'error', 'fatal']))();
  TextColumn get category => text()
      .withDefault(const Constant('general'))
      .check(
        category.isIn(const [
          'general',
          'api',
          'database',
          'render',
          'network',
          'skill',
          'validation',
        ]),
      )();
  TextColumn get message => text()();
  TextColumn get stack => text().nullable()();
  TextColumn get context => text().nullable()(); // JSON
  TextColumn get deviceInfo => text().nullable()(); // JSON
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 12. attached_files — 附属文件（v5 新增）
/// ============================================================
@DataClassName('AttachedFile')
class AttachedFiles extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get fileName => text().withDefault(const Constant(''))();
  TextColumn get fileRole => text()
      .withDefault(const Constant('general'))
      .check(fileRole.isIn(const ['outline', 'material', 'general']))();
  TextColumn get mimeType => text().withDefault(const Constant('text/plain'))();
  TextColumn get content => text().withDefault(const Constant(''))();
  IntColumn get byteSize => integer().withDefault(const Constant(0))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
