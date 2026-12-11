// ─────────────────────────────────────────────────────────────
// drift 表定义 · ops 域
//
// 从 `tables.dart` 按域拆出（结构债 `T-20261209-05` C1-2）：`tables.dart` 只留
// 一个 barrel `export`，全仓既有 import 点与 drift 代码生成输入不变。
// 纯位移：表名/列名/默认值/索引/块内顺序一字未改；跨域外键按「下行依赖」
// （manuscript ← session ← diagnosis，setting ← manuscript）显式 import，
// 不构成循环（门禁 3）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';

/// ============================================================
/// 16. ai_accounts — LLM 多账号（v28，ADR-C91 批次 D-1）
/// 仅存元信息；api_key 存 flutter_secure_storage JSON map（R-029 密钥零 DB 面）
/// ============================================================
@DataClassName('AiAccountRow')
class AiAccounts extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get baseUrl => text()();
  TextColumn get model => text()();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  /// ★ 2026-10-18 活性审查（T-20261018-01 / DECISIONS §4-214 裁1）：
  /// 本列**按设计死**——v28（ADR-C91）建列后零写入、零过滤、零 UI 开关
  /// （全 lib 实测；check_wiring.py 基线豁免在案，负向验证已做）。
  /// 多账号启停功能只有列没有行为；真实需求出现时列已在，接线另批。
  /// 改变此状态（补启停 UI）须先撤 tool/wiring_baseline.json 的豁免。
  BoolColumn get isEnabled => boolean().withDefault(const Constant(true))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 21. backup_history — 数据库备份记录（v29，外来设计文档 §二）
/// type: auto(自动) / manual(手动) / pre_migrate(迁移前自动)
/// status: success / failed / restored
/// file_path 存备份文件绝对路径；错误信息留痕供诊断
/// ============================================================
@DataClassName('BackupHistoryRow')
class BackupHistory extends Table {
  TextColumn get id => text()(); // 备份 ID（UUID）
  TextColumn get type =>
      text().check(type.isIn(const ['auto', 'manual', 'pre_migrate']))();
  TextColumn get filePath => text()();
  IntColumn get fileSize => integer()();
  TextColumn get status =>
      text().check(status.isIn(const ['success', 'failed', 'restored']))();
  TextColumn get errorMessage => text().withDefault(const Constant(''))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 18. pilot_metric_event — 小白冷启动试点埋点事件（ADR-C121 v41）
/// 会话/用户级（session_id 维度，用户级事件 session_id 记 ''），
/// 追加式事件日志，供 C121-2 验收读数离线计算三指标：
///   30 秒产出率 / 可诊断率 / 二轮留存
///   ⚠ 口径降级（ADR-C133 §4.4）：二轮留存 = 复刷率，仅报次留/7留两窗口，
///     只作「产品是否还有人用」的存活信号；禁止用于教学成败判断与立项依据。
/// 事件类型：card_wall_entered · micro_task_submitted · app_opened
///   （可诊断率由 diagnosis_results 按会话 + 时间关联，不在此表）
/// 试点批次专用；正式设计批评估后决定去留（不承诺长期保留）。
/// ============================================================
@DataClassName('PilotMetricEvent')
class PilotMetricEvents extends Table {
  @override
  String get tableName => 'pilot_metric_event';

  TextColumn get id => text()();

  /// 会话 id；用户级事件（如 app_opened）记 ''（单用户 App，用户级语义）
  TextColumn get sessionId => text()();
  TextColumn get eventType => text()();

  /// JSON payload（如 card 类型 + 字数），无则 ''
  TextColumn get payload => text().withDefault(const Constant(''))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ============================================================
/// 19. edit_diff_event — 写作修改事件埋点（ADR-C132 批1 埋点地基，v43）
/// 北极星研讨 §10-4 三项事件（追加式事件日志，与 pilot_metric_event 同范式）：
///   diff       — 位置级 diff：反馈后用户对稿件的修改，定位到变化片段
///                （批 1 在 saveChapterContent 自动捕获）
///   anchor_ack — 指认事件：用户确认教练指认的片段位置（UI 接线批 3）
///   completion — 成稿事件：章节被标记完成（UI 接线批 3）
/// 埋点先行纪律（变体池验收⑤）：A/B 前必须有位置级 diff，无埋点不谈 A/B。
/// ============================================================
@DataClassName('EditDiffEvent')
class EditDiffEvents extends Table {
  @override
  String get tableName => 'edit_diff_event';

  TextColumn get id => text()();

  /// 会话 id；无法确定会话（章节级保存无会话上下文）记 ''
  TextColumn get sessionId => text().withDefault(const Constant(''))();

  TextColumn get chapterId => text()();

  /// 触发该次修改的教练消息 id（可空：无关联反馈的自主修改 / 成稿事件）
  TextColumn get messageId => text().nullable()();

  /// 事件类型：diff | anchor_ack | completion
  TextColumn get eventType => text().check(
    eventType.isIn(const ['diff', 'anchor_ack', 'completion']),
  )();

  /// 变化片段起止（字符偏移，[start, end) 前含后不含；null = 全章）
  IntColumn get anchorStart => integer().nullable()();
  IntColumn get anchorEnd => integer().nullable()();

  /// 变化前后文本（diff 事件必填；anchor_ack 记录被指认片段，completion 可空）
  TextColumn get beforeText => text().nullable()();
  TextColumn get afterText => text().nullable()();

  /// JSON payload（如 diff 段数 / 指认来源），无则 ''
  TextColumn get payload => text().withDefault(const Constant(''))();
  IntColumn get createdAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
