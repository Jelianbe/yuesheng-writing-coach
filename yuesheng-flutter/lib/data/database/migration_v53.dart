// v53 迁移（ADR-0021 · T-20261213-09）：`active_problem` 加 `removed_at` 列。
//
// 软移除轻量方案：不扩 status CHECK 枚举、不做表重建；单列 `ADD COLUMN`
// （范式同 v50 excluded_json / v52 六列）。nullable 无默认 ⇒ 存量行恒 NULL。
//
// 幂等守卫（同 migration_v52.dart）：先 `pragma_table_info('active_problem')`
// 查表存在性——缺表的极老库跳过（交给既有建表链）；再查列存在性——列已存在
// 跳过，重复跑同一条 ALTER 也不会二跑抛 `duplicate column name`。
//
// 惰性列：旧版本安全忽略本列；回滚路径见 ADR-0021 §七（代码回滚后列留存，
// 旧版本只按 status 读，行为退化为「移除过的问题又回来」，数据不丢）。
import 'package:drift/drift.dart';

/// 给 `active_problem` 补齐 v53 的 `removed_at` 列（缺则加、有则跳）。
Future<void> applySchemaV53(GeneratedDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM pragma_table_info('active_problem')")
      .get();
  if (rows.isEmpty) return; // 表不存在（极老库）：跳过，交给既有建表链
  final existing = rows.map((r) => r.read<String>('name')).toSet();
  if (existing.contains('removed_at')) return;
  await db.customStatement(
    'ALTER TABLE active_problem ADD COLUMN removed_at INTEGER',
  );
}
