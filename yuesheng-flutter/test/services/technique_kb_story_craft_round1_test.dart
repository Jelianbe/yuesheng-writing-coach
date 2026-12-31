// R-027 报批稿《拆解一切故事写作》首轮六条（v2 判据式）落地护栏
// 改前应红（4 例全缺）→ 改后绿；断言的是判据关键字，不是台词。
// 落点：plot-design §4.4 / T017 / T025 / T027。
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/skill_registry.dart';
import 'package:writingcoach/services/technique_knowledge_base.dart';

void main() {
  group('story-craft round1 landing (2026-12-31)', () {
    test('plot-design §4.4 中段判据：目标链 + 正向反馈', () {
      final c = skillRegistry['plot-design']!.content;
      expect(c, contains('4.4 中段的两台发动机'));
      expect(c, contains('目标链'));
      expect(c, contains('正向反馈'));
      // 旧 §4.3 不合并、不被替换
      expect(c, contains('4.3 引导生成张力'));
    });

    test('T017 补两条悬念动作：问题领读 + 关键处停顿', () {
      final c = getTechniqueContent(['T017']);
      expect(c, contains('4. **问题领读**'));
      expect(c, contains('5. **关键处停顿**'));
      // 原有 3 条仍在
      expect(c, contains('3. **刻意不揭底**'));
    });

    test('T025 补收尾自查清单（名词短语，不是问句模板）', () {
      final c = getTechniqueContent(['T025']);
      expect(c, contains('**收尾自查**'));
      expect(c, contains('人物弧光'));
      expect(c, contains('不要逐条念给学员'));
      // 清单项不得写成问句
      expect(c, isNot(contains('有没有走完？')));
    });

    test('T027 补「抑制」', () {
      final c = getTechniqueContent(['T027']);
      expect(c, contains('**抑制**'));
      expect(c, contains('翻不了盘'));
      // 既有边界行仍在
      expect(c, contains('绑定 99 部英语电影'));
    });
  });
}
