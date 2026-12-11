// ─────────────────────────────────────────────────────────────
// drift 表定义 · manuscript 域
//
// 从 `tables.dart` 按域拆出（结构债 `T-20261209-05` C1-2）：`tables.dart` 只留
// 一个 barrel `export`，全仓既有 import 点与 drift 代码生成输入不变。
// 纯位移：表名/列名/默认值/索引/块内顺序一字未改；跨域外键按「下行依赖」
// （manuscript ← session ← diagnosis，setting ← manuscript）显式 import，
// 不构成循环（门禁 3）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';

/// ============================================================
/// 1. manuscripts — 作品
/// v25：tags 列（批次94-5 标签落库，JSON string[]）
/// ============================================================
@DataClassName('Manuscript')
class Manuscripts extends Table {
  TextColumn get id => text()();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get genre => text().withDefault(const Constant(''))();
  TextColumn get language => text().withDefault(const Constant('中文'))();
  TextColumn get status => text()
      .withDefault(const Constant('active'))
      .check(status.isIn(const ['active', 'archived']))();
  // 批次94-5：作品标签（JSON string[]，DAO 层 parse/stringify）
  TextColumn get tags => text().withDefault(const Constant('[]'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 2. chapters — 章节（SCHEMA_V1 + v2 last_diagnosed_at + v7 previous_content + v23 volume_id）
/// v24：status CHECK 扩 'archived'（批次94-2 章节回收站软删）
/// ============================================================
@DataClassName('Chapter')
class Chapters extends Table {
  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  // 批次89：卷归属（可空 = 未分卷；删卷时 SET NULL 回未分卷）
  TextColumn get volumeId =>
      text().nullable().references(Volumes, #id, onDelete: KeyAction.setNull)();
  TextColumn get title => text().withDefault(const Constant(''))();
  TextColumn get content => text().withDefault(const Constant(''))();
  TextColumn get previousContent => text().nullable()(); // v7 新增
  IntColumn get wordCount => integer().withDefault(const Constant(0))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  TextColumn get status => text()
      .withDefault(const Constant('draft'))
      .check(
        status.isIn(const ['draft', 'revising', 'complete', 'archived']),
      )();
  IntColumn get lastDiagnosedAt => integer().nullable()(); // v2 新增
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 2.5 volumes — 卷（批次89 卷分组，v23 新增）
/// 卷内章节顺序仍由 chapters.sort_order 决定（同卷内连续）
/// ============================================================
@DataClassName('Volume')
class Volumes extends Table {
  TextColumn get id => text()();
  TextColumn get manuscriptId =>
      text().references(Manuscripts, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text().withDefault(const Constant(''))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();
  IntColumn get updatedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
