// ─────────────────────────────────────────────────────────────
// schema_indexes.dart — 手写索引 DDL 的单一真源
//
// 为什么需要这个文件
// ------------------
// drift 只管 `tables.dart` 里声明的表，**不会**生成普通索引。这些索引必须手写，
// 而此前 `database.dart` 里**写了两遍**（onCreate 一份 35 条、onUpgrade 一份 25 条），
// 去重后应为 36 条 ⇒ 25 条重复、且两条路径**已经分叉**：
//   · 11 个索引只在 onCreate ⇒ 老库升级用户永久缺失
//     （idx_messages_session / idx_diagnosis_* / idx_error_logs_* / idx_sessions_* /
//      idx_active_problem_session / idx_student_model_session）
//   · 1 个索引只在 onUpgrade ⇒ 全新安装用户永久缺失（idx_world_fact_manuscript）
// 这与 `reflection_question` 缺表是同一类病：**两条建库路径各写一遍必然走偏**。
// 收敛到本文件后，onCreate 与 beforeOpen 自愈消费**同一份清单**，分叉在结构上不可能。
//
// ⚠️ 本清单被两处消费：
//   ① `database.dart` 的 onCreate —— 全新安装
//   ② `schema_self_heal.dart` —— 存量库补建（含升级路径）
//   改这里 = 同时改正两条路径。这就是把它抽出来的唯一目的。
//
// ⚠️ 顺序无关（全部 IF NOT EXISTS），但**不要重排**：与 git 历史对齐全靠这个顺序。
// ─────────────────────────────────────────────────────────────

/// 全部手写索引 DDL（`CREATE INDEX IF NOT EXISTS`），共 37 条。
///
/// 消费方须**逐条独立执行并各自兜住异常**：某表缺失时该条会抛
/// `no such table`，不能让它带走其余 35 条。
const List<String> kManualIndexDdls = <String>[
  'CREATE INDEX IF NOT EXISTS idx_chapters_manuscript_id ON chapters(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_chapters_sort_order ON chapters(manuscript_id, sort_order)',
  'CREATE INDEX IF NOT EXISTS idx_sessions_manuscript ON sessions(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_sessions_updated_at ON sessions(updated_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_messages_session ON messages(session_id, timestamp)',
  'CREATE INDEX IF NOT EXISTS idx_messages_type ON messages(message_type)',
  'CREATE INDEX IF NOT EXISTS idx_diagnosis_session ON diagnosis_results(session_id, timestamp)',
  'CREATE INDEX IF NOT EXISTS idx_diagnosis_message ON diagnosis_results(message_id)',
  'CREATE INDEX IF NOT EXISTS idx_diagnosis_target ON diagnosis_results(target_ref_type, target_ref_id)',
  'CREATE INDEX IF NOT EXISTS idx_teaching_state_session ON teaching_state(session_id)',
  'CREATE INDEX IF NOT EXISTS idx_active_problem_session ON active_problem(session_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_student_model_session ON student_model(session_id)',
  'CREATE INDEX IF NOT EXISTS idx_session_reference_session ON session_reference(session_id)',
  'CREATE INDEX IF NOT EXISTS idx_session_reference_target ON session_reference(ref_type, ref_id)',
  'CREATE INDEX IF NOT EXISTS idx_error_logs_level ON error_logs(level, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_error_logs_category ON error_logs(category, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_error_logs_created ON error_logs(created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_attached_files_book ON attached_files(book_id, sort_order)',
  'CREATE INDEX IF NOT EXISTS idx_attached_files_role ON attached_files(book_id, file_role)',
  'CREATE INDEX IF NOT EXISTS idx_teacher_suggestion_session ON teacher_suggestion(session_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_editor_observation_session ON editor_observation(session_id, timestamp)',
  'CREATE INDEX IF NOT EXISTS idx_editor_observation_target ON editor_observation(target_ref_type, target_ref_id)',
  'CREATE INDEX IF NOT EXISTS idx_character_fact_manuscript ON character_fact(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_event_fact_manuscript ON event_fact(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_subplot_fact_manuscript ON subplot_fact(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_outline_entity_manuscript ON outline_entity(manuscript_id)',
  'CREATE INDEX IF NOT EXISTS idx_outline_impression_entity ON outline_impression(entity_id)',
  // 批次89：卷分组索引
  'CREATE INDEX IF NOT EXISTS idx_volumes_manuscript ON volumes(manuscript_id, sort_order)',
  'CREATE INDEX IF NOT EXISTS idx_chapters_volume ON chapters(volume_id)',
  // X-041a P0：训练结果索引（会话级查询 + 症候级追溯）
  'CREATE INDEX IF NOT EXISTS idx_training_results_session ON training_results(session_id, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_training_results_syndrome ON training_results(syndrome_id, created_at DESC)',
  // v29：备份历史索引（按创建时间倒序查最近备份）
  'CREATE INDEX IF NOT EXISTS idx_backup_history_created ON backup_history(created_at DESC)',
  // v43：写作修改事件索引（按章节/会话查事件序列）
  'CREATE INDEX IF NOT EXISTS idx_edit_diff_event_chapter ON edit_diff_event(chapter_id, created_at DESC)',
  // v44：书籍资料库事件表索引（按作品/会话查记录与资料条目）
  'CREATE INDEX IF NOT EXISTS idx_record_entry_manuscript ON record_entry(manuscript_id, status, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_material_entry_manuscript ON material_entry(manuscript_id, created_at DESC)',
  // v31：世界观设定条目索引（原本只写在 onUpgrade 的 `if (from < 31)` 块内
  // ⇒ 全新安装永久缺，靠本清单收口补上）
  'CREATE INDEX IF NOT EXISTS idx_world_fact_manuscript ON world_fact(manuscript_id)',
  // T-20261210-03（v51）：重试失败轮存档按删除时间倒查（真机读数与审计都按时间）。
  'CREATE INDEX IF NOT EXISTS idx_diag_retry_archive_deleted_at ON diagnosis_retry_archive(deleted_at)',
];
