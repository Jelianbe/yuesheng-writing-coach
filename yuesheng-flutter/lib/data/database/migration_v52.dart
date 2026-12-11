// v52 迁移（`T-20261211-*` · 同指纹归组）：`diagnosis_results` 加归因键六列。
//
// 为什么独立成文件：`database.dart` 已 >1400 行，R-019 文件级容差按 1%/批封顶，
// 直接往里塞 40+ 行必红；v46 已有「迁移独立成文件」的先例（`migration_v46.dart`，
// 那一份退役后保留在盘上，本文件则是**在跑**的迁移）。
//
// 与「evidence{source,span} + 设定/剧情分流」**共用这一次 52 号迁移**（舰长
// 2026-12-11 硬约束 4+5 一次 52）：evidence 结构与来源绑定落在 payload /
// observations JSON 内（TEXT 列已够），不需要新列；本批真正动 schema 的只有这
// 六列，故合并为一个版本号，避免两次 build_runner 全量回归。
//
// 六列全部 nullable 无默认 ⇒ 存量行恒 NULL。幂等守卫同 v50（表存在性 + 列存在
// 性）：缺表的老库跳过、不炸升级链；重复跑同一条 ALTER 也不会二跑（先查列）。
import 'package:drift/drift.dart';

/// 给 `diagnosis_results` 补齐 v52 的六列（缺则加、有则跳）。
Future<void> applySchemaV52(GeneratedDatabase db) async {
  final rows = await db
      .customSelect("SELECT name FROM pragma_table_info('diagnosis_results')")
      .get();
  if (rows.isEmpty) return; // 表不存在（极老库）：跳过，交给既有建表链
  final existing = rows.map((r) => r.read<String>('name')).toSet();
  const cols = <String, String>{
    'chapter_hash': 'ADD COLUMN chapter_hash TEXT',
    'prompt_version': 'ADD COLUMN prompt_version TEXT',
    'rule_version': 'ADD COLUMN rule_version TEXT',
    'model_id': 'ADD COLUMN model_id TEXT',
    'temperature_tier': 'ADD COLUMN temperature_tier TEXT',
    // 归组读数专用：NO_OP 过滤**之前**的原始症候 id（见 tables.dart 同名注释）。
    'raw_syndrome_ids': 'ADD COLUMN raw_syndrome_ids TEXT',
  };
  for (final entry in cols.entries) {
    if (existing.contains(entry.key)) continue;
    await db.customStatement('ALTER TABLE diagnosis_results ${entry.value}');
  }
}
