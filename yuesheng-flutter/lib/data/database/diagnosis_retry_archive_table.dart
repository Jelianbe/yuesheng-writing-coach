import 'package:drift/drift.dart';

/// `diagnosis_retry_archive`（v51 · `T-20261210-03`）
///
/// 重试收口会把失败卡的半截 assistant 行**物理删除**，删完就查不到「删掉的是
/// 什么」。本表在删前留一行**指纹** —— 只存长度与 hash，**不存正文**（AC3）。
///
/// 列集合 = 卡面 AC2 逐字枚举：`(message_id, role, message_type, content_len,
/// prefix_hash, deleted_at)` + 主键 `id`。**刻意不加 session_id**：卡面判据未列
/// 该列，跨表反查用 `message_id` 即可。
///
/// ★ 为什么单开一个文件而不塞进 `tables.dart`：那张表定义文件已 1224 行，
/// R-019 的「存量文件变胖」容差按 1%/批 计，塞进去必然顶破；单开新文件
/// （<500 行）则完全不占存量容差，且与 `schema_indexes.dart` /
/// `schema_self_heal.dart` 的「一个关注点一个文件」同向。
@DataClassName('DiagnosisRetryArchiveEntry')
class DiagnosisRetryArchives extends Table {
  @override
  String get tableName => 'diagnosis_retry_archive';

  TextColumn get id => text()();
  TextColumn get messageId => text()();
  TextColumn get role => text()();
  TextColumn get messageType => text()();
  IntColumn get contentLen => integer()();
  TextColumn get prefixHash => text()();
  IntColumn get deletedAt =>
      integer().withDefault(const CustomExpression<int>('unixepoch()'))();

  @override
  Set<Column> get primaryKey => {id};
}
