// ─────────────────────────────────────────────────────────────
// schema_self_heal_test — `beforeOpen` 整表/整索引自愈巡检的契约钉
//
// 钉的是真机故障那一条链（`.ai/team/runs/2026-12-07-诊断流真机根因取证.md`）：
//   老库 `user_version` 已被 drift 推到 head，而 `reflection_question` **从未建过**
//   （历史上 onUpgrade 守卫停在 46，`if (from < 47)` 对 from>=47 永久为假）
//   ⇒ `session_repository.dart` 落 assistant 消息时查该表抛
//   `SqliteException(1): no such table` ⇒ 整笔事务回滚 ⇒ 诊断回复丢失 + 屏幕「⚠ 发送失败」。
// 自愈的职责就是把「声明了但库里没有」的**整表**和**整索引**补齐。
//
// ★ 开关：`schemaSelfHealDisabled()` 在 `flutter test` 下**默认跳过自愈**，
//   理由见施工规格 §3.5 —— 迁移测试的夹具是**人工合成的最小 schema**
//   （`migration_v39_test.dart` #4 只建 `manuscripts` 一张表），自愈会把 31 张表
//   全部凭空建出 ⇒ 拦死那条「缺失表不得被凭空建出」的既有契约。
//   本文件是**唯一**要验证自愈的地方，故逐例显式打开（T0）。
//
// 判据强度总表（每条都写明「改什么会让它红」，见各 test 的 reason 与文件内注释）：
//   T1 正向：残缺 v50 库 → 打开后表/索引补齐，且**日志证明是自愈补的**（防 R4 假绿）
//   T2 负向：**同一份夹具**、仅把自愈关掉 → 表仍缺（paired 差分，证明 T1 非恒真）
//   T3 幂等：同一文件连开两次 → 不抛错、表数与索引数逐项相同
//   T4 红线：已存在的表缺列 → 自愈**不补列**（防职责被扩展成 ALTER）
//   T5 新装：关掉自愈后开空内存库 → 索引集合/列序全对且覆盖升级路径（判据 1–7）
//   T6 开关：关掉自愈后开 v39 最小库 → event_fact 仍不存在（v39:196 契约自愈自扛）
//
// ⚠️ T4 ≠ T6：T4 钉「自愈不补列」，T6 钉「测试环境不自愈」。两条语义不重叠，都不许删。
//
// ⚠️ T5 的判据 1–4 期望值全部以 `kManualIndexDdls` 为源 ⇒ 清单自己列写错时两边
//   一起错、恒真。故必须有**判据 7**：11 条「升级路径曾永久缺失」的索引，列序列
//   期望值取自业务查询反推（每条带 file:line），与清单不同源。实测（注入 A）：
//   把 `idx_messages_session` 改成 `ON messages(timestamp)` 后，判据 1–5 全绿、
//   只有判据 7 红（`schema_self_heal_test.dart` 判据 7 的 expect 行）。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/database_io.dart';
import 'package:writingcoach/data/database/schema_indexes.dart';
import 'package:writingcoach/data/database/schema_self_heal.dart';

// ⚠️ 直连 io 侧：本文件只在 `flutter test`（native）跑，不存在 web 分支。
// 用真实的 `schemaSelfHealDisabled()`（而非在测试里复写一遍开关判据）是刻意的
// —— 自写一遍判据就等于把被测逻辑 mock 掉，T0/T2/T6 会变成测自己的复制品。
import '../../test_support/schema_head.dart';

var _dbSeq = 0;

/// 临时库路径：带单调序号 + 微秒时间戳（范式同
/// `migration_v47_v48_reachability_test.dart:26`），保证同名文件不会串场。
String _tempPath(String tag) {
  final path =
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'yuesheng_selfheal_${tag}_${_dbSeq++}_'
      '${DateTime.now().microsecondsSinceEpoch}.db';
  final f = File(path);
  if (f.existsSync()) f.deleteSync();
  return path;
}

/// 真机故障形态的残缺库：`user_version` 已是 head，但 `reflection_question`
/// **从未建过**、`idx_messages_session` 也没建。
///
/// ★ `user_version = kSchemaHead` 是本夹具的**关键**（不是随手写 50）：
///   `onUpgrade` 只在 `from < schemaVersion` 时才跑，版本已是 head ⇒ 迁移整段跳过
///   ⇒ 唯一能救的只有 `beforeOpen` 自愈。若图省事写成 46，测的就是迁移不是自愈，
///   判据直接失效。
String _createBrokenV50DbFile() {
  final path = _tempPath('broken_v50');
  final db = sqlite3.sqlite3.open(path);
  // 三张表刻意建「够索引用、不代表真实 schema」的最小列集：
  // 目的是让「老库里已有的那几张表」也能承载自己的索引，从而让缺的索引
  // **只有** `idx_messages_session` 一条，判据不受噪声索引失败干扰。
  // `sessions` 故意不含 `pinned` —— 那是 `beforeOpen` 既有的补列兜底，
  // 与本文件要钉的整表自愈无关，留在夹具里只是保持与真库同形。
  db.execute('''
    CREATE TABLE sessions (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL DEFAULT '',
      manuscript_id TEXT,
      created_at INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER
    );
    CREATE TABLE active_problem (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      syndrome_id TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'active',
      created_at INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE messages (
      id TEXT PRIMARY KEY,
      session_id TEXT NOT NULL,
      timestamp INTEGER NOT NULL DEFAULT 0,
      message_type TEXT
    );
  ''');
  db.execute("INSERT INTO sessions (id) VALUES ('s1')");
  db.execute('PRAGMA user_version = $kSchemaHead');
  db.dispose();
  return path;
}

/// v48 两列（`form_fact_count` / `form_structure`）**缺失**的 v50 库。
///
/// 形态取自 `migration_v47_v48_reachability_test.dart` 的 v46 `active_problem`
/// （即加 v48 两列之前的 13 列形态）。`user_version = kSchemaHead` ⇒ onUpgrade
/// 不跑 ⇒ 两列缺失是既有事实，本夹具用来验「自愈会不会越界去补列」。
String _createV50ActiveProblemWithoutV48ColumnsFile() {
  final path = _tempPath('v50_nocols');
  final db = sqlite3.sqlite3.open(path);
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
      evidence_confidence REAL,
      created_at INTEGER NOT NULL DEFAULT 0,
      resolved_at INTEGER,
      updated_at INTEGER
    );
  ''');
  db.execute('PRAGMA user_version = $kSchemaHead');
  db.dispose();
  return path;
}

/// v39 最小 schema 库：**只有** `manuscripts`，`event_fact` 不存在。
///
/// 逐字复刻 `migration_v39_test.dart:95` 的 `createMinimalV38DbFile()`
/// —— T6 守的就是那个文件 `:196` 的契约，夹具不同就守不到同一条。
String _createMinimalV38DbFile() {
  final path = _tempPath('v38_min');
  final db = sqlite3.sqlite3.open(path);
  db.execute('''
    CREATE TABLE manuscripts (
      id         TEXT PRIMARY KEY,
      title      TEXT NOT NULL,
      created_at INTEGER NOT NULL DEFAULT (unixepoch()),
      updated_at INTEGER NOT NULL DEFAULT (unixepoch())
    )
  ''');
  db.execute('PRAGMA user_version = 38');
  db.dispose();
  return path;
}

/// 不经 drift 直读 `sqlite_master` 的表名集合 —— 用于**夹具自证**：
/// 打开库之前先证明「表真的缺」，否则 T1 无从区分「自愈补的」与「本来就有的」。
Set<String> _rawTables(String path) {
  final raw = sqlite3.sqlite3.open(path);
  try {
    final rs = raw.select(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rs.map((r) => r['name'] as String).toSet();
  } finally {
    raw.dispose();
  }
}

Future<List<String>> _columns(AppDatabase db, String table) async {
  final rows = await db
      .customSelect("SELECT name FROM pragma_table_info('$table')")
      .get();
  return rows.map((r) => r.read<String>('name')).toList();
}

/// `{tables, indexes}` 两个计数。**不写死任何期望总数**：
/// 表数随 schema 增长会漂（`version-bump` 铁律 5），本文件只在 T5 钉索引数，
/// 且那里的期望值是 `kManualIndexDdls.length` 这个**单一真源的长度**，不是字面量。
Future<Map<String, int>> _schemaCounts(AppDatabase db) async {
  final tables = await db
      .customSelect(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      )
      .get();
  final indexes = await db
      .customSelect(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'index' AND name LIKE 'idx_%'",
      )
      .get();
  return {'tables': tables.length, 'indexes': indexes.length};
}

void main() {
  // T0：显式开启自愈。`schemaSelfHealDisabled()` = `FLUTTER_TEST=='true' &&
  // !forceSelfHealInTests`，本文件是唯一需要它跑起来的测试。
  // 用 setUp（而非只用 setUpAll）逐例复位：T2 / T5 / T6 会在用例内临时关掉
  // 全局开关做差分，任何一条用例异常中断都不能把关闭态泄漏给后面的用例。
  setUpAll(() => forceSelfHealInTests = true);
  setUp(() => forceSelfHealInTests = true);

  tearDownAll(() {
    forceSelfHealInTests = false;
    // 尽力清理；单文件删失败（Windows 句柄未释放）只吞不报 ——
    // 清理失败绝不能变成用例失败（`version-bump-test-sweep` 铁律 1 的级联形态）。
    for (final f in Directory.systemTemp.listSync().whereType<File>()) {
      if (f.path.contains('yuesheng_selfheal_')) {
        try {
          f.deleteSync();
        } catch (_) {
          // 留到系统临时目录清理，不影响任何判据
        }
      }
    }
  });

  // ── T0 自证：开关真的打开了 ──────────────────────────────
  test('T0 开关契约：本文件内 schemaSelfHealDisabled() == false', () {
    expect(
      schemaSelfHealDisabled(),
      isFalse,
      reason:
          'forceSelfHealInTests=true 时自愈必须处于启用态；'
          '若此条红 ⇒ T1/T4/T5 测的都不是自愈，后面全部读数作废（T0 是前置判据）',
    );
  });

  // ── T1 正向：残缺 v50 库打开后补齐 ────────────────────────
  test('T1 老库缺表（version 已到 head）→ 打开后自愈补齐表与索引', () async {
    final path = _createBrokenV50DbFile();

    // 夹具自证：打开之前，表必须真的不存在。
    final before = _rawTables(path);
    expect(
      before,
      isNot(contains('reflection_question')),
      reason: '夹具自证：reflection_question 在打开前就必须缺失，否则本判据什么都测不到',
    );
    expect(
      before,
      isNot(contains('event_fact')),
      reason: '夹具自证：event_fact 同样缺失（证明本库确实远不完整）',
    );

    // 捕获 debugPrint：T1 的判据强度靠「日志证明表是自愈补的」这一条撑住，
    // 不能把「表存在」单独当作自愈起效的证据（R4：表可能被别处建了）。
    final logs = <String>[];
    final original = debugPrint;
    late AppDatabase db;
    // 只记录、不转发：`debugPrintThrottled` 会排一个 flush timer，在 headless
    // `flutter test` 里留下 pending timer 反而让用例因为别的原因红
    // （假红：看着像自愈失败，实为环境）。
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    try {
      db = AppDatabase.forTesting(NativeDatabase(File(path)));
      // 触发 beforeOpen（drift 懒开库：首次查询才连）
      await db.customSelect('PRAGMA user_version').getSingle();
    } finally {
      debugPrint = original;
    }
    addTearDown(db.close);

    expect(
      await db.tableExists('reflection_question'),
      isTrue,
      reason:
          '真机故障表没被补建 ⇒ 自愈没覆盖整表巡检；'
          '改坏点：注掉 beforeOpen 里的 selfHealSchema 调用、或 _healTables 里加了'
          '错误的 exists 判断（如把 exists 取反）',
    );

    expect(
      logs.where((l) => l.contains('自愈补建缺失表: reflection_question')),
      isNotEmpty,
      reason:
          '表存在但日志里没有自愈痕迹 ⇒ 表是**别处**建的，T1 判据无效（规格 §九 R4）；'
          '改坏点：让 onUpgrade 也建该表、或让日志文案与实际补建解耦',
    );

    final idx = await db
        .customSelect(
          "SELECT name FROM sqlite_master "
          "WHERE type = 'index' AND name = 'idx_messages_session'",
        )
        .get();
    expect(
      idx,
      isNotEmpty,
      reason:
          '索引巡检没跑（或 kManualIndexDdls 里漏了这条）⇒ 老库「能跑但慢」的病还在；'
          '改坏点：schema_self_heal.dart 里删掉 _healIndexes 调用',
    );

    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(
      version.read<int>('user_version'),
      kSchemaHead,
      reason:
          '自愈补表不得改动 user_version（它不是迁移）；'
          '改坏点：自愈里误加 PRAGMA user_version 写入',
    );
  });

  // ── T2 负向：同一夹具，只关自愈 ⇒ 表仍缺 ──────────────────
  test('T2 负向自测：同一份残缺夹具、自愈关闭 ⇒ T1 的产物必须缺失', () async {
    // 先证明「关闭态」在这个运行环境下真的成立。
    // 若此条红 ⇒ 说明 FLUTTER_TEST 前提不成立，后面的差分无意义（不是产品缺陷，
    // 是环境前提破了，报错信息本身指认了原因）。
    forceSelfHealInTests = false;
    expect(
      schemaSelfHealDisabled(),
      isTrue,
      reason:
          '环境前提：flutter test 下 FLUTTER_TEST=true 才存在「关闭自愈」态；'
          '若此条红，T2 的差分不成立，T1 的判据强度本轮未被验证',
    );

    final path = _createBrokenV50DbFile();
    expect(
      _rawTables(path),
      isNot(contains('reflection_question')),
      reason: '与 T1 用同一个生成函数 ⇒ 两边初始状态逐项同源',
    );

    late AppDatabase db;
    try {
      db = AppDatabase.forTesting(NativeDatabase(File(path)));
      await db.customSelect('PRAGMA user_version').getSingle();
    } finally {
      // 无论成败都把开关复位，决不把关闭态泄漏给后续用例
      forceSelfHealInTests = true;
    }
    addTearDown(db.close);

    expect(
      await db.tableExists('reflection_question'),
      isFalse,
      reason:
          '自愈被关掉却仍补出了表 ⇒ 说明表是**迁移或 onCreate** 建的，'
          'T1 的绿与自愈无关（这正是本条要证伪的形态）。'
          '改坏点：把 schemaSelfHealDisabled() 的开关判断删掉（恒不自愈关闭）',
    );
    expect(
      await db.tableExists('event_fact'),
      isFalse,
      reason: '同一条差分对第二张表复算一次，排除「只有 reflection_question 是特例」',
    );
  });

  // ── T3 幂等：连开两次 ────────────────────────────────────
  test('T3 幂等：同一库第二次打开时自愈**零动作**（不补建、不报失败），计数不变', () async {
    final path = _createBrokenV50DbFile();

    /// 打开并收集 debugPrint。★ 判据落在「日志」而不只落在「计数」上：
    /// `_healIndexes` 每条 DDL 都包了 try/catch，若 DDL 不幂等，异常会被吞成
    /// `自愈补建索引失败` 一行日志而**计数完全不变** ⇒ 只数表/索引的版本对本条
    /// 是无效判据（实测：把 IF NOT EXISTS 去掉、保留 try/catch，计数断言仍绿）。
    Future<({AppDatabase db, List<String> logs})> openAndCollect() async {
      final logs = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      final db = AppDatabase.forTesting(NativeDatabase(File(path)));
      try {
        await db.customSelect('PRAGMA user_version').getSingle();
      } finally {
        debugPrint = original;
      }
      return (db: db, logs: logs);
    }

    final first = await openAndCollect();
    final firstCounts = await _schemaCounts(first.db);
    await first.db.close();

    final second = await openAndCollect();
    addTearDown(second.db.close);
    final secondCounts = await _schemaCounts(second.db);

    // 前置：第一次打开必须真的补过东西（否则第二次「零动作」毫无意义）
    expect(
      first.logs.where((l) => l.contains('自愈补建缺失表:')),
      isNotEmpty,
      reason: '第一次打开没有任何补建 ⇒ 后面的「第二次零动作」是空转',
    );
    expect(
      firstCounts['tables'],
      greaterThan(0),
      reason: '防空转：两次都数到 0 时 first == second 会静默通过',
    );

    // 核心判据：第二次打开，自愈必须**完全不出声**。
    // 任何一行「补建」= 有对象被重复创建；任何一行「失败」= DDL 不幂等被
    // try/catch 吞掉了。两种都是幂等性被破坏，必须红。
    expect(
      second.logs.where((l) => l.contains('自愈补建缺失表:')),
      isEmpty,
      reason:
          '第二次打开又补建了表 ⇒ 表建完仍被判为缺失（exists 判据错，或建表未落库）；'
          '改坏点：把 Migrator.createTable 换成不带 IF NOT EXISTS 的手写 CREATE TABLE',
    );
    expect(
      second.logs.where((l) => l.contains('自愈补建索引失败') || l.contains('自愈补建表失败')),
      isEmpty,
      reason:
          '第二次打开有 DDL 执行失败（被 try/catch 吞成日志）⇒ 自愈不幂等，'
          '生产上表现为每次启动都静默失败一遍；'
          '改坏点：把索引 DDL 里的 IF NOT EXISTS 去掉（计数不变，只有这条能抓到）',
    );

    expect(secondCounts, firstCounts, reason: '第二次打开多建/少建了对象 ⇒ 自愈的 DDL 不幂等');
    expect(
      await second.db.tableExists('reflection_question'),
      isTrue,
      reason: '幂等不等于「什么都不做」：第二次也必须看到表在（排除自愈第二次整体跳过）',
    );
  });

  // ── T4 红线：已存在的表缺列 ⇒ 不补列 ──────────────────────
  test('T4 红线：自愈只补整表/整索引，**绝不补列**', () async {
    final path = _createV50ActiveProblemWithoutV48ColumnsFile();
    expect(
      _columnsViaRawSqlite(path, 'active_problem'),
      isNot(contains('form_fact_count')),
      reason: '夹具自证：两列在打开前就必须缺失',
    );

    // 同时证明「自愈这一轮确实跑了」——否则「列没被补」可能只是自愈压根没动
    // （那种情况下本条会假绿）。
    final logs = <String>[];
    final original = debugPrint;
    late AppDatabase db;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    try {
      db = AppDatabase.forTesting(NativeDatabase(File(path)));
      await db.customSelect('PRAGMA user_version').getSingle();
    } finally {
      debugPrint = original;
    }
    addTearDown(db.close);

    expect(
      logs.where((l) => l.contains('自愈补建缺失表:')),
      isNotEmpty,
      reason:
          '自愈这一轮一行补建痕迹都没有 ⇒ 本条的「列没被补」是空转，判据无效；'
          '改坏点：注掉 beforeOpen 的 selfHealSchema 调用',
    );
    expect(
      await db.tableExists('reflection_question'),
      isTrue,
      reason: '自愈确实在补表（对照项），证明下一条「列仍是缺的」有意义',
    );

    final cols = await _columns(db, 'active_problem');
    expect(
      cols,
      isNot(contains('form_fact_count')),
      reason:
          '自愈把 v48 的列补上了 ⇒ 违反规格 §四 红线，且 migration_v50_test.dart:135'
          '「守卫 == schemaVersion」那把牙立即失去威慑（守卫写歪也会被静默补齐，'
          '正是 ADR-0011 要防的形态）；改坏点：在 _healTables 里对已存在的表追加 ALTER',
    );
    expect(cols, isNot(contains('form_structure')), reason: '同上，两列都要钉，不能只钉一列');

    // 正向对照：表本身与它的既有列必须原样在（证明自愈既没删表也没重建表）
    expect(
      cols,
      containsAll(<String>['id', 'session_id', 'syndrome_id']),
      reason: '已存在的表被自愈重建/删改 ⇒ 越过红线（自愈不得 DROP 或重写已有表）',
    );
  });

  // ── T5 新装库零差异：onCreate 消费完整清单 ────────────────
  test('T5 新装：关掉自愈后开空内存库，索引集合与清单逐名一致且覆盖升级路径', () async {
    // ★ 必须关掉自愈：否则自愈会把 onCreate 漏建的索引补齐，本条就被「洗白」了
    //   —— 表面绿而实际 onCreate 仍在漏，正是本文件最危险的一处假绿。
    forceSelfHealInTests = false;
    late AppDatabase db;
    try {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.customSelect('PRAGMA user_version').getSingle();
    } finally {
      forceSelfHealInTests = true;
    }
    addTearDown(db.close);

    // 前置：证明走的是 onCreate 路径（版本被推到 head），不是「什么都没建」
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(
      version.read<int>('user_version'),
      kSchemaHead,
      reason: '空内存库没走完 onCreate ⇒ 后面的索引计数无意义',
    );

    // 判据 1：数量吻合。**期望值与被测对象同源**（都来自 kManualIndexDdls），
    // 它只能钉「onCreate 真的循环消费了清单」，**钉不住清单自己被删条目**
    // —— 删一条清单，两边一起少一条，数量仍然相等（实测：删掉
    // idx_chapters_sort_order 后本条原样全绿）。故它必须配判据 2 才成立。
    final counts = await _schemaCounts(db);
    expect(
      counts['indexes'],
      kManualIndexDdls.length,
      reason:
          'onCreate 建的 idx_ 索引数与清单长度不同 ⇒ onCreate 没循环消费清单'
          '（仍留着旧的 35 条手写块），或清单内有重复条目'
          '（CREATE INDEX IF NOT EXISTS 不报错，但实际数量会小于清单长度）；'
          '改坏点：把 database.dart onCreate 的 for 循环换回手写旧块',
    );

    // 判据 2（**独立期望来源**）：空库里应当存在的索引名，逐个点名必须建出。
    // 名字从清单解析，故与判据 1 一样同源 —— 它钉的是「数量对但名字错了」这一类。
    final declaredSpecs = <String, _IndexSpec>{
      for (final ddl in kManualIndexDdls)
        _parseIndexDdl(ddl).name: _parseIndexDdl(ddl),
    };
    final declaredNames = declaredSpecs.keys.toSet();
    final actualNames = await _indexNames(db);
    expect(
      actualNames,
      containsAll(declaredNames),
      reason: '清单里有索引没被真正建出（数量可能因重复而恰好对上）⇒ onCreate 漏消费了清单',
    );

    // 判据 3（**钉住索引的实质内容**）：每个索引在空库里实际生效的「所属表 + 列序列」
    // 必须与清单声明一致。
    // ★ 为什么必须这一条：只比名字与数量时，把清单里
    //   `ON chapters(manuscript_id, sort_order)` 改成 `ON chapters(volume_id)`
    //   索引名照旧、数量照旧 ⇒ 上面两条**全部照绿**（实测 N11：改坏后 rc=0）。
    //   而这条错法在生产上就是「索引建了但查不走」—— 病与「没建」等价。
    // 用 `PRAGMA index_info` 取真实列序列（结构化），不比对 DDL 文本：
    // 文本比对会因空白/大小写变化假红，而列序列才是 SQLite 实际生效的东西。
    for (final spec in declaredSpecs.values) {
      final actualCols = await _indexColumns(db, spec.name);
      expect(
        actualCols,
        spec.columns,
        reason:
            '索引 ${spec.name} 的实际列序列与清单声明不符（清单要 '
            '${spec.table}${spec.columns}）⇒ 索引建了但查询走不到，'
            '等价于没建；改坏点：把清单 DDL 的 ON 子句列名写错',
      );
    }

    // 判据 4（**真独立来源，防「清单被悄悄删条目 / 列写错」**）：
    // `database.dart` 里 onUpgrade 的 CREATE INDEX 字面量是**历史包袱、不由清单生成**
    // （规格 §5.5 明确不动它），因此它是与清单**互相独立**的第二份证据。
    // 规格 §二 的病根正是「onCreate 与 onUpgrade 各写一遍必然分叉」⇒ 收敛后的不变式是
    // **升级路径出现的每个索引，清单里都有同名同列的条目**。两条都要钉：
    //   · 名字：清单漏条目 ⇒ 该索引全新安装永久缺（§2.1「只在 onUpgrade」病）
    //   · 列序列：清单里该索引的列写错 ⇒ 老库（走 onUpgrade）与新装（走清单）
    //     拿到**两个不同**的索引，分叉以更隐蔽的形态复活
    // 判据 1/2/3 抓不到这两类：它们全部以清单为期望值，清单自身被改时同源同错。
    // ⚠️ 覆盖面：onUpgrade 只有 25 条，故「只在 onCreate 的 11 条」**不被本条覆盖**。
    //    那一类由判据 7（业务查询反推列序列）补上 —— 本条仍然抓不到它，
    //    因为 onUpgrade 里根本没有那 11 条的字面量。
    final upgradeSpecs = _indexSpecsInUpgradeSource();
    expect(
      upgradeSpecs,
      isNotEmpty,
      reason: '没从 database.dart 解析到任何 onUpgrade 索引字面量 ⇒ 判据 4 空转',
    );
    for (final up in upgradeSpecs) {
      final declared = declaredSpecs[up.name];
      expect(
        declared,
        isNotNull,
        reason:
            '升级路径建了清单里没有的索引 $up ⇒ 清单不是并集真源，'
            '该索引只属于老库、全新安装永久缺（规格 §2.1 的「只在 onUpgrade」病）；'
            '改坏点：从 kManualIndexDdls 里删掉该条目',
      );
      expect(
        declared!.columns,
        up.columns,
        reason:
            '索引 ${up.name} 的列序列在两条路径上不一致（清单=$declared.columns '
            'onUpgrade=${up.columns}）⇒ 老库与新装拿到两个不同的索引，'
            '正是规格 §二 说要消灭的分叉；'
            '改坏点：把清单里 ${up.name} 的 ON 子句列名写错（名字与数量都不变，'
            '只有本条能发现）',
      );
    }

    // 判据 5 的前置自守（**防「名单自己少一条」**）：
    // 判据 5 与判据 7 都以 `_kUpgradePathMissingIndexes` 当第二来源，但这份名单
    // 本身若被删掉一条，两条判据会**同时沉默**——这与本卡原始病根**同构**
    // （用被测对象给自己当期望值），只是抬了一层：变成「用一份手写名单给另一份
    // 手写名单当第二来源」。
    // 主理人实测坐实：把 `idx_diagnosis_target` 同时从 `schema_indexes.dart` 的
    // 清单与这份名单里删掉 ⇒ 7 例全绿 rc=0。
    // 故长度必须自守：名单的 11 是规格 §2.1 的留档数字，不是本文件的派生值，
    // 它只该因「规格被重新裁定」而变，不该因「手滑删一行」而变。
    expect(
      _kUpgradePathMissingIndexes,
      hasLength(11),
      reason:
          '11 条名单必须自守长度：清单与名单被同时删同一条时，'
          '判据 5 与判据 7 会同时沉默（原始病根抬高一层）⇒ '
          '该索引在老库与新装两条路径上一起消失且无人报警；'
          '改坏点：从 _kUpgradePathMissingIndexes 删掉任一条'
          '（与清单同删时判据 1–4 也全绿，只有本条能发现）',
    );

    // 判据 5（**第三份独立证据，专门防「只在 onCreate 的那 11 条被悄悄删掉」**）：
    // 规格 §2.1 的机器比对留档列出了「升级路径永久缺失的 11 个索引」—— 这份名单
    // 是收敛**之前**从两条路径的源码差异算出来的，**不是从清单读出来的**，
    // 因此判据 1–4 全部以清单为期望值时抓不到的那一类，只有它能抓：
    // 把这 11 条中的任一条从 `kManualIndexDdls` 删掉，数量 / 名字 / 列序列 /
    // onUpgrade 覆盖**全部照绿**（删了之后清单与库仍自洽），
    // 但老库用户永久缺这条 —— 正是本卡要修的病本身。
    expect(
      declaredNames,
      containsAll(_kUpgradePathMissingIndexes.map((e) => e.name)),
      reason:
          '清单漏了规格 §2.1 留档「升级路径永久缺失」的索引 ⇒ 老库升上来的用户'
          '永久缺这条（onCreate 有、onUpgrade 没有的历史分叉没被收敛干净）；'
          '改坏点：从 kManualIndexDdls 里删掉 idx_messages_session 等条目',
    );

    // 判据 7（**判据 5 与判据 3 的交叉，专治「名字对、列写错」**）：
    // 判据 5 只比名字，判据 3 的期望值来自清单 ⇒ 这 11 条里**清单自己把列写错**时，
    // 判据 1/2/3/4/5 全部照绿。柯有据注入 A 已实测坐实这一处真红：
    // 把 `idx_messages_session` 的 `(session_id, timestamp)` 改成 `(timestamp)`，
    // 7 例全绿 rc=0 —— 而生产上「按会话列消息」再也走不到这条索引，与没建等价。
    //
    // 期望值来自 [_kUpgradePathMissingIndexes] 的**业务查询反推**（每条带 file:line
    // 证据），与清单不同源；实际值取 `PRAGMA index_info`（SQLite 真正据以决策的
    // 列序列），不比对 DDL 文本（空白/大小写会假红）。
    for (final expected in _kUpgradePathMissingIndexes) {
      final actualCols = await _indexColumns(db, expected.name);
      expect(
        actualCols,
        isNotEmpty,
        reason:
            '索引 ${expected.name} 在新建库上不存在 ⇒ 判据 7 对该条空转；'
            '先修判据 2/3（清单里该条没被 onCreate 建出）。证据应来自 '
            '${expected.evidence}',
      );
      expect(
        actualCols,
        expected.columns,
        reason:
            '索引 ${expected.name} 的实际列序列 $actualCols ≠ 业务查询反推的期望 '
            '${expected.columns}（证据：${expected.evidence}）⇒ '
            '索引建了但真实查询走不到它，与「没建」等价；'
            '改坏点：把清单里 ${expected.name} 的 ON 子句列写错/漏列'
            '（名字与数量都不变，只有本条与判据 3 交叉后才能发现）',
      );
    }

    // 判据 6（**反向的那一条**）：规格 §2.1 同时留档「只在 onUpgrade、全新安装
    // 永久缺」的 `idx_world_fact_manuscript`。判据 5 覆盖不到它，
    // 故单列一条钉它确实进了清单 —— 否则「新装用户永久缺这条」的病原样保留。
    expect(
      declaredNames,
      contains('idx_world_fact_manuscript'),
      reason:
          '规格 §2.1 留档「只在 onUpgrade、全新安装永久缺」的那 1 个索引没进清单 ⇒ '
          '新装用户仍永久缺它（收敛没覆盖反向分叉）',
    );
  });

  // ── T6 开关契约：测试环境默认不自愈 ───────────────────────
  test('T6 开关：forceSelfHealInTests=false 时 v39 最小库的 event_fact 仍不存在', () async {
    forceSelfHealInTests = false;
    expect(
      schemaSelfHealDisabled(),
      isTrue,
      reason:
          '开关失效（恒为 false）⇒ 自愈会在所有迁移测试里启动；'
          '改坏点：删掉 schemaSelfHealDisabled() 里的 FLUTTER_TEST 判断',
    );

    late AppDatabase db;
    try {
      db = AppDatabase.forTesting(
        NativeDatabase(File(_createMinimalV38DbFile())),
      );
      await db.customSelect('PRAGMA user_version').getSingle();
    } finally {
      forceSelfHealInTests = true;
    }
    addTearDown(db.close);

    expect(
      await db.tableExists('event_fact'),
      isFalse,
      reason:
          '自愈在 flutter test 下把 event_fact 凭空建出 ⇒ 直接拦死 '
          'migration_v39_test.dart:196「缺失表不得被凭空建出」。'
          '本条把那条契约从「别人的测试顺带保护」变成自愈自己负责：'
          '开关一被删，先红在这里，不必等 v39 那条红',
    );
    // 对照：版本照旧推到 head（证明 onUpgrade 正常跑完、缺表不是因为链路断了）
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(
      version.read<int>('user_version'),
      kSchemaHead,
      reason: 'v38 最小库必须仍能升到 head；若版本没动，上面的「表不存在」是链路断了的副产物',
    );
  });
}

/// 不经 drift 直读某表的列名（夹具自证用）。
List<String> _columnsViaRawSqlite(String path, String table) {
  final raw = sqlite3.sqlite3.open(path);
  try {
    final rs = raw.select("SELECT name FROM pragma_table_info('$table')");
    return rs.map((r) => r['name'] as String).toList();
  } finally {
    raw.dispose();
  }
}

/// 一条「升级路径曾永久缺失」索引的期望口径：**名字 + 列序列 + 证据出处**。
///
/// [columns] 是**期望值**，取自该索引在业务代码里**实际服务的查询**
/// （谁按什么条件过滤、按什么排序），**不是**抄 `kManualIndexDdls`，
/// 也**不是**从 `PRAGMA` / `database.g.dart` 回读。
///
/// 为什么必须另找来源：判据 1/2/3/4 的期望值全部以清单为源，清单自己列写错时
/// 两边一起错 ⇒ 恒真。柯有据注入 A 实测坐实：把 `idx_messages_session` 的
/// `ON messages(session_id, timestamp)` 改成 `ON messages(timestamp)`，
/// 索引名与数量都不变、判据 1–5 **全部照绿 rc=0**，而生产上就是
/// 「索引建了但按会话列消息走不到它」——病与「没建」等价。
class _ExpectedIndexColumns {
  const _ExpectedIndexColumns(this.name, this.columns, this.evidence);

  /// 索引名（与 `kManualIndexDdls` 里的条目同名，用于交叉）。
  final String name;

  /// 期望列序列：按 `PRAGMA index_info` 的 seqno 升序。
  final List<String> columns;

  /// 「这条索引服务哪个查询、在哪个文件哪一行」—— 红的时候照着这行复核即可。
  final String evidence;
}

/// 规格 §2.1 机器比对留档：**收敛前**「只在 onCreate 建、升级路径永久缺」的 11 个索引。
///
/// 这份表**故意硬编码**，不 import 任何生产常量 —— 它是本卡唯一能与
/// `kManualIndexDdls` **互相独立**的第三份证据。若改成从清单派生，就等于
/// 「用被测对象给自己当期望值」，删清单条目时两边一起少、断言恒真
/// （实测：判据 1–4 在删掉 `idx_chapters_sort_order` 之外的条目时全部照绿）。
///
/// 名单（11 个名字）来源：施工规格 §2.1 的 11 行表，逐条照抄。
/// **列序列**来源：逐条自己核的业务查询（见每条 `evidence`），核法见下方说明。
///
/// ⚠️ 三条诚实边界（不许当成已覆盖）：
///   · **名单长度另有 T5 内的 `hasLength(11)` 自守**（清单与名单被同删一条时，
///     判据 5 与判据 7 会同时沉默 —— 不用本表的注释兜，用断言兜）。
///   · `idx_diagnosis_message` / `idx_diagnosis_target` 在 SQL 谓词层**无消费者**
///     （全仓 `select(_db.diagnosisResults)` 的 where 只有 `session_id` / `status`；
///     `messageId.equals` / `targetRefId.equals` 在 diagnosis 侧零命中）。审计已判
///     这两条**索引**为死索引（`.ai/reports/2026-10-01-audit-5-diagnosis-completeness.md`
///     P2-1）。故期望值不是查询反推，强度弱一档，见各自 `evidence`。
///     ★ 但**列本身是活列**，只是数据在 Dart 内存侧被消费（见各自 `evidence` 里
///     的消费方行号）—— **不要**因「无 SQL 消费」就主张删列或删索引：删索引是
///     DDL 变更，从 `kManualIndexDdls` 删掉只会让新装没有、老库还有，再制造一次
///     两条路径分叉，正是本卡要消灭的东西。
///   · 只钉**列序列**，不钉每条列的 ASC/DESC 标志：`idx_sessions_updated_at` 是
///     `updated_at DESC`，而 `idx_messages_session` 是 ASC 列却服务 `ORDER BY
///     timestamp`（SQLite 可反向扫 B 树，ASC 索引同样服务 DESC 排序）⇒
///     「列标志必须等于查询排序方向」不是有效不变式，钉它等于钉实现细节。
const List<_ExpectedIndexColumns> _kUpgradePathMissingIndexes =
    <_ExpectedIndexColumns>[
      // 按会话列消息，再按时间升序 —— where session_id = ? order by timestamp
      _ExpectedIndexColumns(
        'idx_messages_session',
        <String>['session_id', 'timestamp'],
        'session_repository.dart:505-508 listMessages: '
            'where(t.sessionId.equals(sessionId)) + '
            'orderBy(OrderingTerm(expression: t.timestamp))',
      ),
      // 按作品查/复用会话
      _ExpectedIndexColumns(
        'idx_sessions_manuscript',
        <String>['manuscript_id'],
        'session_repository.dart:114-123 getOrCreateSessionForManuscript: '
            'where(t.manuscriptId.equals(manuscriptId))',
      ),
      // 会话列表按更新时间倒序；按章节找最近更新会话
      _ExpectedIndexColumns(
        'idx_sessions_updated_at',
        <String>['updated_at'],
        'session_repository.dart:290-294 listSessions + :198-202 '
            'findSessionForChapter: orderBy(updatedAt DESC)',
      ),
      // 取最新诊断 / 诊断历史：where session_id = ? order by timestamp DESC
      _ExpectedIndexColumns(
        'idx_diagnosis_session',
        <String>['session_id', 'timestamp'],
        'diagnosis_repository.dart:329-335 getLatestDiagnosis + :342-348 '
            'listDiagnosisHistory: where(sessionId) + orderBy(timestamp DESC)',
      ),
      // 列活跃 / 被驳回症候：where session_id = ? and status = ?
      _ExpectedIndexColumns(
        'idx_active_problem_session',
        <String>['session_id', 'status'],
        'diagnosis_repository.dart:502-509 listActiveProblems + :541-546 '
            'listRejectedProblems: where(sessionId & status.equals(...))',
      ),
      // 学生模型全部读写都按 session 定位
      _ExpectedIndexColumns(
        'idx_student_model_session',
        <String>['session_id'],
        'student_model_repository.dart:25/114/172/215/309/378: '
            '全部 where(t.sessionId.equals(sessionId))，无其它过滤维度',
      ),
      // 按级别过滤 + 时间倒序
      _ExpectedIndexColumns(
        'idx_error_logs_level',
        <String>['level', 'created_at'],
        'error_log_repository.dart:100 (t.level.equals) + '
            ':110-111 orderBy(createdAt DESC)',
      ),
      // 按分类过滤 + 时间倒序
      _ExpectedIndexColumns(
        'idx_error_logs_category',
        <String>['category', 'created_at'],
        'error_log_repository.dart:101 (t.category.equals) + '
            ':110-111 orderBy(createdAt DESC)',
      ),
      // 纯时间倒序 / 按 since 过滤
      _ExpectedIndexColumns(
        'idx_error_logs_created',
        <String>['created_at'],
        'error_log_repository.dart:103 (createdAt >= since) + :110-111 / :129 '
            'orderBy(createdAt DESC)',
      ),
      // ⚠️ 无 SQL 层消费：期望值来源弱一档（列存在性 + 单列无可换序）
      _ExpectedIndexColumns(
        'idx_diagnosis_message',
        <String>['message_id'],
        '【无 SQL 层消费】全仓 where(t.messageId...) 在 diagnosisResults 上零命中；'
            '审计 P2-1 已判该索引为死索引（.ai/reports/2026-10-01-audit-5-diagnosis-'
            'completeness.md）。期望值来源 = 列在表上确实存在'
            '（database.g.dart:2832 message_id）+ 单列索引不存在换序余地 ⇒ '
            '本条只能抓「改成了别的列」，抓不到「本该做复合索引却做成单列」。'
            '★ 该列**是活列**，只是数据在 Dart 内存侧被消费、不走 SQL 谓词：'
            'diagnosis_card.dart:307（getAllDiagnosisRows 取回后在 Dart 里做 '
            'lastIndexWhere 定位本轮）、session_export_service.dart:81（导出时'
            '逐行取值）。删它会打断这两处，不可当死列处理',
      ),
      // ⚠️ 无 SQL 层消费：期望值来源弱一档（表定义列序 + 姊妹索引写法一致）
      _ExpectedIndexColumns(
        'idx_diagnosis_target',
        <String>['target_ref_type', 'target_ref_id'],
        '【无 SQL 层消费】targetRefType.equals / targetRefId.equals 在 '
            'diagnosisResults 上零命中（仅写入：diagnosis_repository.dart:198-199）。'
            '★ 该两列**是活列**，数据在 Dart 内存侧被真实消费：'
            'message_injector_observation.dart:205（本书已诊断章节键集合；C1-5 '
            '第 2 批由 message_injector.dart 迁出）、'
            'story_structure_profile.dart:51、m3_milestone_events.dart:86（里程碑'
            '建图）—— 三处都是先 listDiagnosesForManuscript 取回、再在 Dart 里 '
            'where(r.targetRefType == \'chapter\') ⇒ 不走 SQL 谓词，删列会打断它们。'
            '期望值来源 = ① 表定义列声明序 tables.dart:165-169'
            '（targetRefType 在 targetRefId 之前）；② 姊妹索引写法一致性 '
            'database.dart:336 idx_editor_observation_target ON '
            'editor_observation(target_ref_type, target_ref_id)。'
            '⚠️ ② 只能证明「两处写法一致」，**不是**「有查询在用它」的证据：'
            '柯有据 EXPLAIN QUERY PLAN 实测 idx_editor_observation_target 自身也是'
            '死索引（editor_observation 的全部查询 —— repository:111/130/147/157/'
            '171/181 共 6 处 —— 谓词只落在 session_id / message_id 上，无一走 '
            'target 两列）',
      ),
    ];

/// 一条 `CREATE INDEX` DDL 的解析结果：索引名 + 所属表 + 列序列。
class _IndexSpec {
  _IndexSpec(this.name, this.table, this.columns);
  final String name;
  final String table;
  final List<String> columns;

  @override
  String toString() => '$name on $table(${columns.join(', ')})';
}

/// 解析 `CREATE INDEX [IF NOT EXISTS] <name> ON <table>(<col>, ...)`。
///
/// 解析失败一律 `fail` 而不是返回空值：空值会让 T5 的集合/列比对**静默少一项**
/// 却仍通过 —— 「工具说它解析了」必须回读验证（`version-bump-test-sweep` 铁律 2）。
_IndexSpec _parseIndexDdl(String ddl) {
  final m = RegExp(
    r'CREATE\s+INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?([A-Za-z_][A-Za-z0-9_]*)'
    r'\s+ON\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)',
    caseSensitive: false,
  ).firstMatch(ddl);
  if (m == null) {
    fail('kManualIndexDdls 里有条目解析不出 name/table/columns，T5 的比对会静默失真: $ddl');
  }
  final cols = m
      .group(3)!
      .split(',')
      .map((c) => c.trim().split(RegExp(r'\s+')).first)
      .where((c) => c.isNotEmpty)
      .toList();
  if (cols.isEmpty) {
    fail('kManualIndexDdls 里有条目解析出空列序列: $ddl');
  }
  return _IndexSpec(m.group(1)!, m.group(2)!, cols);
}

/// 空库里实际存在的 `idx_%` 索引名集合。
Future<Set<String>> _indexNames(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'index' AND name LIKE 'idx_%'",
      )
      .get();
  return rows.map((r) => r.read<String>('name')).toSet();
}

/// 某索引**实际生效**的列序列（按 `PRAGMA index_info` 的列序号排列）。
///
/// 用结构化的 `index_info` 而不是比对 `sqlite_master.sql` 文本：
/// 文本会因空白/大小写/`IF NOT EXISTS` 残留而假红，而列序列才是 SQLite
/// 真正据以决定「查得到走不走这条索引」的东西（行为口径，非实现细节）。
Future<List<String>> _indexColumns(AppDatabase db, String index) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM pragma_index_info('$index') ORDER BY seqno",
      )
      .get();
  return rows.map((r) => r.read<String>('name')).toList();
}

/// 从 `lib/data/database/database.dart` 源码里解析 **onUpgrade 仍在用的**索引名。
///
/// 为什么读源码：onUpgrade 那 25 条 DDL 是**没有收进清单**的历史包袱（规格 §5.5 明确
/// 不动它），因此它是与 `kManualIndexDdls` **互相独立**的第二份证据 ——
/// 这是 T5 唯一能抓到「清单被悄悄删条目」的手段。只读不改，且**只解析不执行**。
/// 从源码解析 onUpgrade 里每个索引的 name/table/columns。
///
/// 保留列序列是为了让 T5 能钉「两条路径的同一索引列序列必须一致」——
/// 只比名字时，清单里把列写错不会红（实测 N11：改坏后仍 rc=0）。
Set<_IndexSpec> _indexSpecsInUpgradeSource() {
  final f = File('lib/data/database/database.dart');
  if (!f.existsSync()) {
    // 宁可红不静默跳过（与 `migration_v50_test.dart` 的 `_databaseSource()` 同源写法）
    fail(
      '找不到 lib/data/database/database.dart（CWD=${Directory.current.path}）'
      '⇒ 清单与升级路径的一致性无法核对，本例判红',
    );
  }
  final src = f.readAsStringSync();
  // onUpgrade 里存在跨行拼接的 DDL（`CREATE INDEX ... ` + `'ON table(...)'`），
  // 故先把源码里的字符串拼接折成单串再解析，否则会漏掉那几条（实测：
  // database.dart:857/898/1148/1187/1191 都是跨行形态）。
  final normalized = src.replaceAll(RegExp(r"'\s*\n\s*'"), ' ');
  final specs = <_IndexSpec>{};
  for (final m in RegExp(
    r"CREATE\s+INDEX\s+(?:IF\s+NOT\s+EXISTS\s+)?([A-Za-z_][A-Za-z0-9_]*)"
    r"\s+ON\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)\)",
    caseSensitive: false,
  ).allMatches(normalized)) {
    final cols = m
        .group(3)!
        .split(',')
        .map((c) => c.trim().split(RegExp(r'\s+')).first)
        .where((c) => c.isNotEmpty)
        .toList();
    if (cols.isNotEmpty) {
      specs.add(_IndexSpec(m.group(1)!, m.group(2)!, cols));
    }
  }
  return specs;
}
