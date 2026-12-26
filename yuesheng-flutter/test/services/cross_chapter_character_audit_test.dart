import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_chapter_character_audit.dart';

void main() {
  CharacterChapterClaim claim(String name, String attr, int ch, String value) =>
      (name: name, attribute: attr, chapterOrder: ch, value: value);

  group('判据：只在 ≥2 章且值真的不同才判', () {
    test('两章不同值 ⇒ 一条，章号升序、带分母', () {
      final audit = buildCrossChapterCharacterAudit(
        totalChapters: 8,
        claims: [claim('黑山羊', '年龄', 3, '19'), claim('黑山羊', '年龄', 1, '17')],
      );
      expect(audit, isNotNull);
      expect(audit!.shifts, hasLength(1));
      final s = audit.shifts.single;
      expect(s.characterName, '黑山羊');
      expect(s.attribute, '年龄');
      expect(s.points.map((p) => p.chapterOrder), [1, 3]);
      expect(
        s.describe(audit.totalChapters),
        '黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」（2/8 章）',
      );
    });

    test('两章同值 ⇒ null（一致不是问题）', () {
      expect(
        buildCrossChapterCharacterAudit(
          totalChapters: 5,
          claims: [claim('甲', '职业', 1, '捕快'), claim('甲', '职业', 2, '捕快')],
        ),
        isNull,
      );
    });

    test('只有一章有断言 ⇒ null（单章谈不上跨章）', () {
      expect(
        buildCrossChapterCharacterAudit(
          totalChapters: 5,
          claims: [claim('甲', '职业', 2, '捕快')],
        ),
        isNull,
      );
    });

    test('同章多值 ⇒ 每章取最早一条，不产跨章条目', () {
      // 同一章内先写 17 后改 19：属「同章前后不一」，不是跨章。
      expect(
        buildCrossChapterCharacterAudit(
          totalChapters: 3,
          claims: [claim('甲', '年龄', 2, '17'), claim('甲', '年龄', 2, '19')],
        ),
        isNull,
      );
    });

    test('第三处回到旧值 ⇒ 值去重，只留首见章', () {
      final audit = buildCrossChapterCharacterAudit(
        totalChapters: 5,
        claims: [
          claim('甲', '年龄', 1, '17'),
          claim('甲', '年龄', 3, '19'),
          claim('甲', '年龄', 5, '17'),
        ],
      );
      final s = audit!.shifts.single;
      expect(s.points.map((p) => p.chapterOrder), [1, 3]);
      expect(s.points.map((p) => p.value), ['17', '19']);
    });

    test('空名 / 空属性 / 空值 / 非正章号 ⇒ 整条跳过，不猜号', () {
      expect(
        buildCrossChapterCharacterAudit(
          totalChapters: 5,
          claims: [
            claim('  ', '年龄', 1, '17'),
            claim('甲', ' ', 2, '19'),
            claim('甲', '年龄', 3, '  '),
            claim('乙', '年龄', 0, '17'),
            claim('乙', '年龄', 4, '19'),
          ],
        ),
        isNull,
      );
    });

    test('多人物多属性 ⇒ 按 (人物, 属性) 稳定排序', () {
      final audit = buildCrossChapterCharacterAudit(
        totalChapters: 4,
        claims: [
          claim('乙', '年龄', 1, '17'),
          claim('乙', '年龄', 2, '19'),
          claim('甲', '职业', 1, '捕快'),
          claim('甲', '职业', 2, '账房'),
          claim('甲', '年龄', 1, '30'),
          claim('甲', '年龄', 3, '31'),
        ],
      );
      expect(audit!.shifts.map((s) => '${s.characterName}/${s.attribute}'), [
        '乙/年龄',
        // 字典序按码位：「年」(U+5E74) 先于「职」(U+804C)。
        '甲/年龄',
        '甲/职业',
      ]);
    });
  });

  group('落库往返：payload 不能刷新即失', () {
    test('toJson → jsonDecode → fromJson 全字段复原', () {
      final audit = buildCrossChapterCharacterAudit(
        totalChapters: 8,
        claims: [claim('黑山羊', '年龄', 1, '17'), claim('黑山羊', '年龄', 3, '19')],
      )!;
      final round = CrossChapterCharacterAudit.fromJson(
        jsonDecode(jsonEncode(audit.toJson())),
      )!;
      expect(round.totalChapters, 8);
      final s = round.shifts.single;
      expect(s.describe(round.totalChapters), audit.shifts.single.describe(8));
    });

    test('坏输入 / 空条目 / 分母不足 ⇒ null', () {
      expect(CrossChapterCharacterAudit.fromJson(null), isNull);
      expect(CrossChapterCharacterAudit.fromJson('oops'), isNull);
      expect(
        CrossChapterCharacterAudit.fromJson(const {'chapters': 3}),
        isNull,
      );
      expect(
        CrossChapterCharacterAudit.fromJson(const {
          'chapters': 3,
          'shifts': <Object>[],
        }),
        isNull,
      );
      expect(
        CrossChapterCharacterAudit.fromJson(const {
          'chapters': 1,
          'shifts': [
            {
              'name': '甲',
              'attr': '年龄',
              'points': [
                {'ch': 1, 'v': '17'},
                {'ch': 2, 'v': '19'},
              ],
            },
          ],
        }),
        isNull,
        reason: '分母 1 章 ⇒ 谈不上跨章，整表 null 而不是照渲',
      );
    });

    test('单条坏点 / 值全同 ⇒ 该条跳过，不丢整表', () {
      final audit = CrossChapterCharacterAudit.fromJson(const {
        'chapters': 5,
        'shifts': [
          {
            'name': '甲',
            'attr': '年龄',
            'points': [
              {'ch': 1, 'v': '17'},
              {'ch': 'x', 'v': '19'},
            ],
          },
          {
            'name': '乙',
            'attr': '职业',
            'points': [
              {'ch': 1, 'v': '捕快'},
              {'ch': 2, 'v': '捕快'},
            ],
          },
          {
            'name': '丙',
            'attr': '身份',
            'points': [
              {'ch': 2, 'v': '学徒'},
              {'ch': 4, 'v': '掌柜'},
            ],
          },
        ],
      });
      expect(audit!.shifts, hasLength(1));
      expect(audit.shifts.single.characterName, '丙');
    });
  });
}
