// ─────────────────────────────────────────────────────────────
// drift 表定义 — barrel（结构债 `T-20261209-05` C1-2 拆分后）
//
// 表类本体按域落在同目录：
//   tables_manuscript.dart（作品/章节/卷）
//   tables_session.dart（会话/消息/引用/应用态/错误日志/附件）
//   tables_diagnosis.dart（诊断/教学态/在办问题/学员模型/教师建议/观察/训练）
//   tables_setting.dart（人物/事件/支线/大纲/世界观/设定条目与标签/素材/记录/反思）
//   tables_ops.dart（试点埋点/编辑差分/账号/备份）
//
// 本文件只做 re-export：`database.dart` 与全仓既有 import 点一行都不用改；
// drift 代码生成仍从同一个 barrel 见到全部表类。
// ─────────────────────────────────────────────────────────────

export 'tables_manuscript.dart';
export 'tables_session.dart';
export 'tables_diagnosis.dart';
export 'tables_setting.dart';
export 'tables_ops.dart';
