// ─────────────────────────────────────────────────────────────
// character_assertion_modality_test — T-20261219-18 / ADR-0025
//
// 覆盖（报批稿 §五 R-3 / R-4）：
//   R-3 存量兼容：无新键 JSON ⇒ fromDbJson 成功且 narrator / speaker=null；
//       '[]' ⇒ 空表不抛；非 Map 脏条目跳过、其余存活；DB 侧非法 modality 降级
//       narrator（I-2，不抛）。
//   R-4 协议侧 fail-closed：tryFromJson 遇非法枚举 ⇒ 返回 null 丢条；
//       缺键 ⇒ narrator；speech 无 speaker ⇒ 保留且 speaker=null；
//       narrator 层读侧恒忽略 speaker（I-3）。
//   重建点保真：withStaleMark / withStatus / withNegative /
//       withChapterSortOrder 透传 modality / speaker（I-1）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/types/character_types.dart';

CharacterAssertion _base({
  String attribute = '生死',
  String value = '已死',
  String? modality,
  String? speaker,
}) => CharacterAssertion(
  attribute: attribute,
  value: value,
  timestamp: 1,
  status: 'confirmed',
  modality: modality ?? 'narrator',
  speaker: speaker,
);

void main() {
  group('R-3 DB 回读兼容（fromDbJson / parseAssertions）', () {
    test('缺键 ⇒ narrator / speaker=null（存量语义零变化）', () {
      final a = CharacterAssertion.fromDbJson(const {
        'attribute': '生死',
        'value': '已死',
        'timestamp': 1,
      });
      expect(a.modality, 'narrator');
      expect(a.speaker, isNull);
    });

    test("'[]' ⇒ 空表，不抛", () {
      final list = CharacterFactRepository.parseAssertions('[]');
      expect(list, isEmpty);
    });

    test('非法 modality（数字 / 未知枚举）⇒ 降级 narrator，不抛', () {
      final numeric = CharacterAssertion.fromDbJson(const {
        'attribute': '性格',
        'value': '冷静',
        'modality': 123,
      });
      expect(numeric.modality, 'narrator');

      final unknown = CharacterAssertion.fromDbJson(const {
        'attribute': '性格',
        'value': '冷静',
        'modality': 'MONOLOGUE',
      });
      expect(unknown.modality, 'narrator');
    });

    test('非 Map 脏条目跳过，其余存活', () {
      final list = CharacterFactRepository.parseAssertions(
        '['
        '{"attribute":"生死","value":"已死","timestamp":1},'
        '"我不是对象",'
        '{"attribute":"籍贯","value":"B城","timestamp":2}'
        ']',
      );
      expect(list.length, 2);
      expect(list.first.attribute, '生死');
      expect(list.last.attribute, '籍贯');
    });

    test('DB 侧 speech + speaker 往返保真', () {
      final list = CharacterFactRepository.parseAssertions(
        '[{"attribute":"生死","value":"没死","timestamp":5,'
        '"modality":"speech","speaker":"阿禾"}]',
      );
      expect(list.single.modality, 'speech');
      expect(list.single.speaker, '阿禾');
    });
  });

  group('R-4 协议侧 fail-closed（tryFromJson）', () {
    test('非法枚举 ⇒ 返回 null 丢条（不降级成 narrator）', () {
      expect(
        CharacterAssertion.tryFromJson(const {
          'attribute': '生死',
          'value': '没死',
          'modality': 'dialog',
        }),
        isNull,
      );
      expect(
        CharacterAssertion.tryFromJson(const {
          'attribute': '生死',
          'value': '没死',
          'modality': 'Speech',
        }),
        isNull,
      );
    });

    test('缺键 ⇒ narrator，speaker=null', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '生死',
        'value': '已死',
      });
      expect(a!.modality, 'narrator');
      expect(a.speaker, isNull);
    });

    test('speech 无 speaker ⇒ 保留该条，speaker=null（I-4）', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '生死',
        'value': '没死',
        'modality': 'speech',
      });
      expect(a, isNotNull);
      expect(a!.modality, 'speech');
      expect(a.speaker, isNull);
    });

    test('speech + speaker ⇒ 保真读出', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '生死',
        'value': '没死',
        'modality': 'speech',
        'speaker': '阿禾',
      });
      expect(a!.modality, 'speech');
      expect(a.speaker, '阿禾');
    });

    test('thought 层 + speaker ⇒ 保真读出', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '身份',
        'value': '伪装者',
        'modality': 'thought',
        'speaker': '阿禾',
      });
      expect(a!.modality, 'thought');
      expect(a.speaker, '阿禾');
    });

    test('narrator 层读侧恒忽略 speaker（I-3）', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '籍贯',
        'value': 'B城',
        'modality': 'narrator',
        'speaker': '路人',
      });
      expect(a!.modality, 'narrator');
      expect(a.speaker, isNull);
    });

    test('speaker 空串 ⇒ 按 null 处理', () {
      final a = CharacterAssertion.tryFromJson(const {
        'attribute': '生死',
        'value': '没死',
        'modality': 'speech',
        'speaker': '   ',
      });
      expect(a!.speaker, isNull);
    });
  });

  group('重建点保真（I-1：改稿/裁决/负断言/身份载体不丢层）', () {
    test('withStaleMark 透传 modality / speaker', () {
      final src = _base(modality: 'speech', speaker: '阿禾');
      final out = src.withStaleMark(chapterHash: 'h');
      expect(out.modality, 'speech');
      expect(out.speaker, '阿禾');
    });

    test('withStatus 透传 modality / speaker（确认不改层，I-6）', () {
      final src = _base(modality: 'speech', speaker: '阿禾');
      final out = src.withStatus('confirmed');
      expect(out.modality, 'speech');
      expect(out.speaker, '阿禾');
    });

    test('withNegative 透传 modality / speaker', () {
      final src = _base(modality: 'thought', speaker: '阿禾');
      final out = src.withNegative(true);
      expect(out.modality, 'thought');
      expect(out.speaker, '阿禾');
    });

    test('withChapterSortOrder 透传 modality / speaker', () {
      final src = _base(modality: 'speech', speaker: '阿禾');
      final out = src.withChapterSortOrder(3);
      expect(out.modality, 'speech');
      expect(out.speaker, '阿禾');
    });
  });

  group('toJson 序列化', () {
    test('speech + speaker ⇒ 两键落盘；narrator ⇒ 不写 speaker 键', () {
      final speech = _base(modality: 'speech', speaker: '阿禾').toJson();
      expect(speech['modality'], 'speech');
      expect(speech['speaker'], '阿禾');

      final narrator = _base().toJson();
      expect(narrator['modality'], 'narrator');
      expect(narrator.containsKey('speaker'), isFalse);
    });

    test('toJson → fromDbJson 往返保真', () {
      final src = _base(modality: 'thought', speaker: '林晚');
      final round = CharacterAssertion.fromDbJson(src.toJson());
      expect(round.modality, 'thought');
      expect(round.speaker, '林晚');
    });
  });
}
