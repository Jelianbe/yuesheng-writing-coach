// ─────────────────────────────────────────────────────────────
// migration_v53_test — ADR-0021 `active_problem.removed_at`（软移除惰性列）
//
// 覆盖（判据见 `.ai/adr/0021-active_problem软移除-removed_at轻量方案.md` §四/§九）：
//   M1 v52 存量库升级：加列成功 / 存量行恒 NULL / 四表行数不变 / 升到 kSchemaHead
//   M2 幂等：同一库连开两次不抛错、列仍在、存量行仍 NULL
//   M3 边界：极老库无 active_problem 表 → 表存在性守卫跳过，升级不抛错
//
// ★ 沿用 v50 咬合：`_checkGuardEqualsSchemaVersion()` —— onUpgrade 早退守卫值
//   必须 == schemaVersion 且全文件恰好一处（ADR-0011 静默跳过的机器闸）。
//
// ⚠️ M1 夹具是手写 v52 DDL（active_problem 无 removed_at 列）；跨轮次残留会撞
//   `table already exists`，每个用例各写独立临时文件。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'package:writingcoach/data/database/database.dart';

import '../../test_support/schema_head.dart';

var _dbSeq = 0;

String _tempPath(String tag) {
  final path =
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'yuesheng_v53_${tag}_${_dbSeq++}_${DateTime.now().microsecondsSinceEpoch}.db';
  final f = File(path);
  if (f.existsSync()) f.deleteSync();
  return path;
}

/// v52 存量库：四表各 1 行（供「迁移后行数不变」断言），active_problem 无 removed_at。
String createV52DbFile() {
  final path = _tempPath('v52');
  final db = sqlite3.sqlite3.open(path);
  db.execute('''
    CREATE TABLE sessions (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL DEFAULT 0
    )
  ''');
  db.execute('''
    CREATE TABLE messages (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      role TEXT NOT NULL DEFAULT 'user',
      content TEXT NOT NULL DEFAULT ''
    )
  ''');
  db.execute('''
    CREATE TABLE diagnosis_results (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      message_id TEXT NOT NULL,
      syndromes TEXT NOT NULL DEFAULT '[]'
    )
  ''');
  db.execute('''
    CREATE TABLE active_problem (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      syndrome_id TEXT NOT NULL,
      syndrome_name TEXT NOT NULL DEFAULT '',
      severity TEXT NOT NULL DEFAULT 'L2',
      status TEXT NOT NULL DEFAULT 'active',
      confirmation_status TEXT NOT NULL DEFAULT 'suspected',
      teaching_state TEXT,
      confirmed_at INTEGER,
      form_fact_count INTEGER,
      form_structure TEXT,
      evidence_confidence REAL,
      created_at INTEGER NOT NULL DEFAULT (unixepoch()),
      resolved_at INTEGER,
      updated_at INTEGER
    )
  ''');
  db.execute("INSERT INTO sessions (id) VALUES ('s1')");
  db.execute("INSERT INTO messages (id, session_id) VALUES ('m1', 's1')");
  db.execute(
    "INSERT INTO diagnosis_results (id, session_id, message_id) "
    "VALUES ('dr1', 's1', 'm1')",
  );
  db.execute(
    "INSERT INTO active_problem (id, session_id, syndrome_id, syndrome_name, status) "
    "VALUES ('ap1', 's1', 'P001', '视角跳跃', 'active')",
  );
  db.execute('PRAGMA user_version = 52');
  db.dispose();
  return path;
}

/// 没有 `active_problem` 表的库（`user_version = 52`）：v53 块靠表存在性守卫
/// 跳过，直接 ALTER 会抛「no such table」。
String createNoActiveProblemDbFile() {
  final path = _tempPath('no_table');
  final db = sqlite3.sqlite3.open(path);
  db.execute('''
    CREATE TABLE sessions (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL DEFAULT 0
    )
  ''');
  db.execute('PRAGMA user_version = 52');
  db.dispose();
  return path;
}

Future<AppDatabase> _openPath(String path, {bool autoClose = true}) async {
  final db = AppDatabase.forTesting(NativeDatabase(File(path)));
  await db.customSelect('PRAGMA user_version').getSingle();
  if (autoClose) addTearDown(db.close);
  return db;
}

Future<Set<String>> _columns(AppDatabase db, String table) async {
  final rows = await db
      .customSelect("SELECT name FROM pragma_table_info('$table')")
      .get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

Future<int> _count(AppDatabase db, String table) async {
  final rows = await db.customSelect("SELECT COUNT(*) AS n FROM $table").get();
  return rows.single.read<int>('n');
}

String _databaseSource() {
  for (final candidate in <String>[
    'lib/data/database/database.dart',
    '../lib/data/database/database.dart',
  ]) {
    final f = File(candidate);
    if (f.existsSync()) return f.readAsStringSync();
  }
  fail(
    '找不到 lib/data/database/database.dart（CWD=${Directory.current.path}）'
    '⇒ 守卫契约无法核对，本例判红',
  );
}

void _checkGuardEqualsSchemaVersion() {
  final src = _databaseSource();
  final ver = RegExp(
    r'int\s+get\s+schemaVersion\s*=>\s*(\d+)\s*;',
  ).firstMatch(src);
  final guards = RegExp(
    r'if\s*\(\s*from\s*>=\s*(\d+)\s*\)\s*return\s*;',
  ).allMatches(src).toList();
  expect(ver, isNotNull, reason: 'schemaVersion 声明形态变了 ⇒ 本契约需同步更新');
  expect(guards, hasLength(1), reason: 'onUpgrade 的早退守卫应恰好一处；多处 ⇒ 无法确定哪个是版本闸门');
  final head = int.parse(ver!.group(1)!);
  final guard = int.parse(guards.single.group(1)!);
  expect(
    guard,
    head,
    reason:
        '守卫 $guard < schemaVersion $head ⇒ `from ∈ [$guard, $head)` 的存量库'
        '被整段静默跳过（新列不建、user_version 照写）；两种都判红。',
  );
}

void main() {
  group('v53 active_problem.removed_at（ADR-0021）', () {
    test('M1 v52 存量库升级：加列 / 存量行恒 NULL / 四表行数不变 / 版本升到 head', () async {
      _checkGuardEqualsSchemaVersion();

      final db = await _openPath(createV52DbFile());

      expect(await _columns(db, 'active_problem'), contains('removed_at'));

      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), kSchemaHead);

      // 存量行恒 NULL（不回填、不写 resolved_at）
      final rows = await db
          .customSelect(
            'SELECT status, resolved_at, removed_at FROM active_problem WHERE id = \'ap1\'',
          )
          .get();
      expect(rows, hasLength(1));
      expect(rows.single.read<String>('status'), 'active');
      expect(rows.single.readNullable<int>('resolved_at'), isNull);
      expect(rows.single.readNullable<int>('removed_at'), isNull);

      // 四表行数迁移前后不变（夹具各 1 行）
      expect(await _count(db, 'sessions'), 1);
      expect(await _count(db, 'messages'), 1);
      expect(await _count(db, 'diagnosis_results'), 1);
      expect(await _count(db, 'active_problem'), 1);
    });

    test('M2 幂等：同一库连开两次不抛错，列仍在、存量行仍 NULL', () async {
      final path = createV52DbFile();
      final db1 = await _openPath(path, autoClose: false);
      await db1.close();

      final db2 = await _openPath(path);
      expect(await _columns(db2, 'active_problem'), contains('removed_at'));
      final rows = await db2
          .customSelect(
            'SELECT removed_at FROM active_problem WHERE id = \'ap1\'',
          )
          .get();
      expect(rows.single.readNullable<int>('removed_at'), isNull);
      expect(await _count(db2, 'active_problem'), 1);
    });

    test('M3 边界：极老库无 active_problem 表 → v53 块跳过，升级不抛错', () async {
      final db = await _openPath(createNoActiveProblemDbFile());
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), kSchemaHead);
      expect(await _columns(db, 'active_problem'), isEmpty);
    });
  });
}
