// ─────────────────────────────────────────────────────────────
// 表述层禁令收窄（T-20261206-10 · 口径甲）
//
// 依据：设计稿 §3「Editor 只出观察，不出建议；建议单一出口归 Teacher」
// （舰长 2026-12-10 裁：卡面 AC1 原写「Editor 允许建议」是转写走形，
// 以设计稿 §3 为准）。
//
// 这批用例是**文本契约**：断言注入串里「哪几类句被允许、哪几类仍禁」。
// 它们不能证明模型一定照做（那是模型侧读数），但能把「禁令被改宽/改窄」
// 这件事在门禁上钉住 —— 删掉任何一句约束即变红。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/agent_skills.dart';
import 'package:writingcoach/services/teacher_validator.dart'
    show kTaskTypes, kTeachingDecisions;

void main() {
  group('Editor 表述面：现象 + 预计效果允许，建议不出（单一出口归 Teacher）', () {
    final editor = kEditorObservationSkillContent;

    test('AC1-a Editor 显式声明「不出建议」，并点名建议出口是 Teacher', () {
      expect(
        editor,
        contains('不出建议'),
        reason:
            'Editor 必须显式声明不出建议（设计稿 §3；旧文本只禁「评价/命令」，'
            '没把「建议」单列 ⇒ 被误当成可出）',
      );
      expect(editor, contains('建议单一出口'));
    });

    test('AC1-b Editor 允许两类句被单列成「允许」条目', () {
      expect(editor, contains('允许：现象句'), reason: '现象句此前混在「强制现象句」里，没有独立「允许」条目');
      expect(editor, contains('允许：预计效果句'));
    });

    test('AC1-c 预计效果句的主语约束与「非真实读者数据」补注在位', () {
      expect(editor, contains('基于技法推断，非真实读者数据'));
      expect(editor, contains('这种写法'));
      expect(editor, isNot(contains('读者会觉得')), reason: '不得把 AI 没有的读者数据写成实证');
    });

    test('AC2 三类负例仍被禁（评价句 / 修改命令 / 代写正文）', () {
      expect(editor, contains('角色缺乏成长'), reason: '评价句负例必须在位');
      expect(editor, contains('应该增加冲突'), reason: '修改命令负例必须在位');
      expect(editor, contains('禁止：代写正文'), reason: '代写红线必须显式成条');
      expect(editor, contains('不得直接产出改好的段落'));
    });

    test('AC2-b 负例分属独立禁令条目（不是一段混写）', () {
      expect(editor, contains('禁止：评价句'));
      expect(editor, contains('禁止：修改命令'));
    });

    test('AC4 reader_impact 字段名未改，只在定义上补注', () {
      expect(editor, contains('"reader_impact"'));
      expect(editor, contains('不声称掌握真实读者反应'), reason: '补注须同时约束主语与不冒充读者数据');
    });

    test('观察维度仍是 9 个（本批不动判据面）', () {
      const dims = [
        'character_agency',
        'character_depth',
        'pacing_control',
        'conflict_dynamics',
        'narrative_turn',
        'theme_expression',
        'plot_mechanics',
        'world_consistency',
        'dialogue_dynamics',
      ];
      for (final d in dims) {
        expect(editor, contains(d), reason: '维度 id $d 不得因本批改名/丢失');
      }
    });
  });

  group('Teacher 表述面：可给叙事方向建议，任务契约不放宽', () {
    final teacher = kTeacherSkillContent;

    test('AC3-a Teacher 显式允许叙事方向建议，且声明建议单一出口在本 agent', () {
      expect(teacher, contains('叙事方向建议'));
      expect(teacher, contains('建议单一出口在 Teacher'));
    });

    test('AC3-b 方向建议的三条护栏在位（不下命令 / 不给成稿 / 不替学员决定）', () {
      expect(teacher, contains('不下命令'));
      expect(teacher, contains('不给成稿'));
      expect(teacher, contains('不替学员做决定'));
    });

    test('AC3-c training_task 四类任务契约不变（skill 文本 + validator 枚举）', () {
      expect(kTaskTypes, equals(['rewrite', 'analyze', 'compare', 'generate']));
      for (final t in kTaskTypes) {
        expect(teacher, contains(t), reason: 'skill 文本须保留任务类型 $t');
      }
      expect(
        kTeachingDecisions,
        equals(['encourage', 'guide', 'train', 'defer']),
        reason: '四档决策枚举不得因本批变动',
      );
    });

    test('反硬编码话术五句仍在（旧护栏不因本批丢失）', () {
      for (final s in ['不使用固定话术模板', '标准答案', '自主组织话术', 'AI 现场生成', '标准回复']) {
        expect(teacher, contains(s), reason: '旧护栏子串「$s」必须逐字保留');
      }
    });
  });
}
