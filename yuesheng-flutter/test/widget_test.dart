import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/main.dart';
import 'test_support/schema_head.dart';

void main() {
  // 批次 0 占位测试：仅验证 YueshengApp 类型存在（批次63 改为 ConsumerStatefulWidget 启动门）。
  // 不 pumpWidget，避免触发数据库初始化（path_provider 在纯 widget test 不可用）。
  // 数据库初始化的真源验证由 main.dart 的 DatabaseVerifyPage 在真机/集成测试中完成。
  test('YueshengApp 类型存在且为 ConsumerStatefulWidget', () {
    const app = YueshengApp();
    expect(app, isA<ConsumerStatefulWidget>());
  });

  // 批次 0 四闸验证：DB 能开 + onCreate 建表 + PRAGMA 正确
  // 用内存数据库验证新建路径（onCreate 建 v12 最终形态）。
  // onUpgrade 路径（老库升级）在有真实用户数据时才需要，当前是全新 Flutter 项目无老库。
  test('数据库 onCreate 建表 + PRAGMA 正确', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      // 1. 验证 14 张业务表存在（排除 sqlite 内部表）
      final tables = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
          )
          .get();
      final tableNames = tables.map((r) => r.read<String>('name')).toSet();

      const expectedTables = {
        'manuscripts',
        'chapters',
        'sessions',
        'messages',
        'diagnosis_results',
        'teaching_state',
        'active_problem',
        'student_model',
        'session_reference',
        'app_state',
        'error_logs',
        'attached_files',
        'teacher_suggestion',
        'editor_observation',
        'character_fact',
        'event_fact',
        'subplot_fact',
        'outline_entity',
        'outline_impression',
        'volumes',
        'ai_accounts',
        'backup_history',
        'world_fact',
        'setting_entry',
        'setting_link',
        'setting_tag',
        // ADR-C121（小白冷启动试点 v41）→ 40 pilot_metric_event 试点埋点表
        'pilot_metric_event',
        // ADR-C132 批1（写作修改事件 v43）→ edit_diff_event 埋点表
        'edit_diff_event',
        // ADR-C143（书籍资料库 v44）→ record_entry / material_entry 事件表
        'record_entry',
        'material_entry',
        // E-8（对话思考题回收 v47）→ reflection_question
        'reflection_question',
        // T-20261210-03（v51）→ diagnosis_retry_archive 重试失败轮指纹存档
        'diagnosis_retry_archive',
      };
      expect(tableNames.length, 33, reason: '应有 33 张业务表');
      for (final t in expectedTables) {
        expect(tableNames.contains(t), true, reason: '缺少表: $t');
      }

      // 2. 验证 user_version = kSchemaHead（drift schemaVersion；批次89 → 23，批次94-2 → 24
      // chapters.status CHECK 扩 'archived'；批次94-5 → 25 manuscripts.tags 列；
      // 批次96+ → 26 新增 volumes 之外的 schema bump；
      // C78 批次1 → 27 角色标签页列：character_fact.aliases/status，
      // event_fact.stale/chapter_hash；ADR-C91 → 28 ai_accounts 表；
      // v29 → backup_history 备份记录表；
      // E1（书籍级成长叙事）→ 31 world_fact 世界观设定条目表；
      // P0-1 教学线 → 32 training_results 自评三维证据；
      // 设定库第四批 → 33 character_fact/world_fact description 正文列；
      // 第二批 → 34 setting_entry「其他」开放容器表；
      // 第二批 L2 → 35 character_fact.pinned 用户钉选列；
      // 互链 → 36 setting_link 条目互链表；
      // 标签 → 37 setting_tag 条目标签表；
      // 批1·N2 → 38 training_results.user_rating 自评档位；
      // N12-F3b → 39 fact 层章号身份列：event_fact.chapter_sort_order，
      //   subplot_fact.introduced/resolved_chapter_sort_order）
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(
        version.read<int>('user_version'),
        kSchemaHead,
        reason: 'schemaVersion 应为 $kSchemaHead',
      );

      // 2.5 批次71：验证 messages.references_json 列存在
      final cols = await db
          .customSelect(
            "SELECT name FROM pragma_table_info('messages') WHERE name='references_json'",
          )
          .get();
      expect(cols.length, 1, reason: 'messages 表缺少 references_json 列');

      // 3. 验证 foreign_keys = ON（beforeOpen 回调设置）
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(
        fk.read<int>('foreign_keys'),
        1,
        reason: 'foreign_keys 必须开启（PRD 级联删除依赖）',
      );

      // 4. 验证关键索引存在（抽查 3 个）
      final indexes = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'idx_%' ORDER BY name",
          )
          .get();
      final indexNames = indexes.map((r) => r.read<String>('name')).toSet();
      expect(
        indexNames.contains('idx_chapters_manuscript_id'),
        true,
        reason: '缺少章节索引',
      );
      expect(
        indexNames.contains('idx_messages_session'),
        true,
        reason: '缺少消息索引',
      );
      expect(
        indexNames.contains('idx_active_problem_session'),
        true,
        reason: '缺少问题索引',
      );
    } finally {
      await db.close();
    }
  });
}
