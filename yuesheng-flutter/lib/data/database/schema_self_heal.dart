// ─────────────────────────────────────────────────────────────
// schema_self_heal.dart — 存量库「整表 / 整索引缺失」自愈巡检
//
// 解决的问题
// ----------
// `onUpgrade` 是按版本块逐段执行的，历史上守卫写错过（ADR-0011：守卫停在 46 ⇒
// v47/v48 对 from>=46 的库**整段静默跳过**，drift 仍写新 user_version ⇒ 用户看到
// 「已是最新」而表根本没建）。修复只保证「今后不再漏」，**修不回已经漏掉的老库**：
//   · 2026-10-06 装机的真库升到 v50，`reflection_question` 从未存在
//     ⇒ assistant 消息落库时 `_extractReflectionQuestions` 查它必抛
//     `SqliteException(1): no such table` ⇒ 事务回滚 ⇒ 诊断消息丢失 + 屏幕「⚠ 发送失败」
//     （真机 logcat 实证，见 .ai/team/runs/2026-12-07-诊断流真机根因取证.md）
//   · 同一类病还有 11 个索引只在 onCreate 建 ⇒ 老库永久缺
//
// 本文件就是那个兜底：启动时把「声明了但库里没有」的表和索引补齐。
//
// ★★ 红线：只补**整表**和**整索引**，绝不补列 ★★
// 列缺失仍归 `onUpgrade` 的 ALTER + 每版本夹具测试负责。
// 若自愈把列也兜了，`migration_v50_test.dart:135`「守卫 == schemaVersion」这把牙
// 就失去威慑：守卫写歪也不会有人发现，因为自愈会静默补齐 —— 那正是 ADR-0011
// 要防的形态。**不要扩展本文件的职责。**
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'schema_indexes.dart';

/// 测试显式开启自愈的开关（生产恒 false）。见 `schemaSelfHealDisabled()`。
///
/// 迁移测试的夹具是人工合成的最小 schema（如 v39 #4 只建 manuscripts 一张表），
/// 那种库自愈一跑就会把 32 张表全部补出 ⇒ 拦死既有契约。故 `flutter test` 下
/// 默认关闭；只有验证自愈本身的用例把它置 true。
bool forceSelfHealInTests = false;

/// 补齐「数据库声明了但库里不存在」的表与索引。
///
/// [exists] 由 `AppDatabase.tableExists` 注入（**不在此处另写判据**：
/// 同一判据两处各写一遍必然走偏，见 migration_v46.dart:47-49）。
///
/// 全程 fail-safe：单表 / 单索引失败只留痕不抛出 —— 自愈是兜底，
/// 兜不住也不能让 App 起不来。
Future<void> selfHealSchema(
  GeneratedDatabase db, {
  required Future<bool> Function(String table) exists,
}) async {
  await _healTables(db, exists: exists);
  await _healIndexes(db);
}

/// 整表巡检：声明了但 sqlite_master 里没有的，用 drift 自己生成 DDL 补建。
///
/// 用 [Migrator.createTable] 而非手抄 DDL 的理由：它从 `tables.dart` 的定义
/// 现生成 `CREATE TABLE IF NOT EXISTS`（drift migration.dart:309）⇒ 补出来的表
/// 与全新安装建的表**逐字节等价**，不可能漂移。
///
/// ⚠️ 表名一律取 [TableInfo.actualTableName]，**不要**按 Dart 类名推蛇形：
/// `ActiveProblems` → `active_problem`（单数）、`StudentModels` → `student_model`
/// （单数），踩坑留档见 `migration_v46.dart:58-73`。
Future<void> _healTables(
  GeneratedDatabase db, {
  required Future<bool> Function(String table) exists,
}) async {
  final migrator = Migrator(db);
  for (final table in db.allTables) {
    final name = table.actualTableName;
    try {
      if (await exists(name)) continue;
      await migrator.createTable(table);
      debugPrint('[DB] 自愈补建缺失表: $name');
    } catch (e) {
      // 自愈失败不阻断启动（表补不上时业务路径各自有缺表守卫）
      debugPrint('[DB] 自愈补建表失败（已跳过）: $name $e');
    }
  }
}

/// 整索引巡检：清单里每条独立执行，单条失败不带走其余。
///
/// 单条兜异常是必需的：索引所属的表若同样缺失，该条会抛 `no such table`；
/// 表补建在前（见 [selfHealSchema] 的调用顺序），但顺序不构成保证。
Future<void> _healIndexes(GeneratedDatabase db) async {
  for (final ddl in kManualIndexDdls) {
    try {
      await db.customStatement(ddl);
    } catch (e) {
      debugPrint('[DB] 自愈补建索引失败（已跳过）: $e');
    }
  }
}
