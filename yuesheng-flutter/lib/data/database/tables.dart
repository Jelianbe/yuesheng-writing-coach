// ─────────────────────────────────────────────────────────────
// drift 表定义 barrel（结构债 `T-20261209-05` C1-2）
//
// 原 `tables.dart`（1269 行）按域拆为下列文件；本文件只做 re-export，全仓
// import 点与 drift 代码生成输入不变。跨域外键按下行依赖显式 import
// （manuscript ← session ← diagnosis，manuscript ← setting/facts/ops），无循环。
// 判据：表名/列名/默认值/CHECK/索引/索引名一字未改。
// ─────────────────────────────────────────────────────────────

export 'tables_manuscript.dart';
export 'tables_session.dart';
export 'tables_diagnosis.dart';
export 'tables_facts.dart';
export 'tables_setting.dart';
export 'tables_ops.dart';
