// ─────────────────────────────────────────────────────────────
// conflict_detector_layers_test — T-20261219-18 / ADR-0025（报批稿 R-5/R-6/R-7）
//
// AC-3 双向 + 话语层三通道：
//   R-5 跨层（narrator × speech）⇒ 不报矛盾，出 1 条 mismatch；
//   R-6 同层（两条 narrator 互斥）⇒ 仍报矛盾（该报的不被吞并）；
//   R-7 同 speaker 两值 ⇒ 出 1 条 shift；不同 speaker ⇒ 不比较；
//       speaker=null 的 speech/thought ⇒ 不参与比较（I-4）。
//
// 夹具一律 status:'confirmed'——isActiveAssertion 只收 confirmed，
// 否则两臂皆空、判据恒真。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/conflict_detector.dart';
import 'package:writingcoach/types/character_types.dart';

CharacterAssertion _a({
  required String attribute,
  required String value,
  int? chapter,
  int timestamp = 1,
  String modality = 'narrator',
  String? speaker,
}) => CharacterAssertion(
  attribute: attribute,
  value: value,
  chapter: chapter,
  timestamp: timestamp,
  status: 'confirmed',
  modality: modality,
  speaker: speaker,
);

void main() {
  group('R-5 AC-3 正向：跨层不报矛盾，只出 mismatch', () {
    test('叙述者「已死」+ 角色台词「没死」⇒ conflicts 0 / mismatch 1', () {
      final input = [
        (
          name: '阿禾',
          assertions: [
            _a(attribute: '生死', value: '已死', chapter: 1, timestamp: 1),
            _a(
              attribute: '生死',
              value: '没死',
              chapter: 5,
              timestamp: 2,
              modality: 'speech',
              speaker: '阿禾',
            ),
          ],
        ),
      ];

      expect(detectCharacterConflicts(input), isEmpty, reason: '跨层不得报矛盾（I-5）');
      final speech = detectSpeechLayerObservations(input);
      expect(speech.length, 1);
      expect(speech.single.kind, 'mismatch');
      expect(speech.single.description, contains('阿禾'));
      expect(speech.single.description, contains('台词'));
    });

    test('内心层与档案不一致 ⇒ mismatch（内心 口径）', () {
      final input = [
        (
          name: '林晚',
          assertions: [
            _a(attribute: '身份', value: '捕快', chapter: 1, timestamp: 1),
            _a(
              attribute: '身份',
              value: '伪装者',
              chapter: 5,
              timestamp: 2,
              modality: 'thought',
              speaker: '林晚',
            ),
          ],
        ),
      ];
      expect(detectCharacterConflicts(input), isEmpty);
      final speech = detectSpeechLayerObservations(input);
      expect(speech.single.kind, 'mismatch');
      expect(speech.single.description, contains('内心'));
    });
  });

  group('R-6 AC-3 反向：同层两条 narrator 互斥仍报矛盾', () {
    test('narrator × narrator 异值 ⇒ 恰 1 条矛盾', () {
      final input = [
        (
          name: '阿禾',
          assertions: [
            _a(attribute: '生死', value: '已死', chapter: 1, timestamp: 1),
            _a(attribute: '生死', value: '没死', chapter: 5, timestamp: 2),
          ],
        ),
      ];
      final conflicts = detectCharacterConflicts(input);
      expect(conflicts.length, 1);
      expect(conflicts.single.attribute, '生死');
    });
  });

  group('R-7 自述↔自述（shift）与不比较边界', () {
    test('同一 speaker 两值 ⇒ conflicts 0 / shift 1', () {
      final input = [
        (
          name: '阿禾',
          assertions: [
            _a(
              attribute: '身份',
              value: '捕快',
              chapter: 1,
              timestamp: 1,
              modality: 'speech',
              speaker: '阿禾',
            ),
            _a(
              attribute: '身份',
              value: '画师',
              chapter: 5,
              timestamp: 2,
              modality: 'speech',
              speaker: '阿禾',
            ),
          ],
        ),
      ];
      expect(detectCharacterConflicts(input), isEmpty);
      final speech = detectSpeechLayerObservations(input);
      expect(speech.length, 1);
      expect(speech.single.kind, 'shift');
      expect(speech.single.description, contains('自述变化'));
    });

    test('不同 speaker 说法不同 ⇒ 不比较（0 / 0）', () {
      final input = [
        (
          name: '众人',
          assertions: [
            _a(
              attribute: '籍贯',
              value: 'B城',
              chapter: 1,
              timestamp: 1,
              modality: 'speech',
              speaker: '阿禾',
            ),
            _a(
              attribute: '籍贯',
              value: 'C城',
              chapter: 5,
              timestamp: 2,
              modality: 'speech',
              speaker: '林晚',
            ),
          ],
        ),
      ];
      expect(detectCharacterConflicts(input), isEmpty);
      expect(detectSpeechLayerObservations(input), isEmpty);
    });

    test('speaker=null 的 speech/thought ⇒ 不参与比较（I-4）', () {
      final input = [
        (
          name: '阿禾',
          assertions: [
            _a(attribute: '籍贯', value: 'B城', chapter: 1, timestamp: 1),
            _a(
              attribute: '籍贯',
              value: 'C城',
              chapter: 5,
              timestamp: 2,
              modality: 'speech',
            ),
          ],
        ),
      ];
      expect(detectCharacterConflicts(input), isEmpty);
      expect(detectSpeechLayerObservations(input), isEmpty);
    });

    test('自述与档案同值 ⇒ 不出 mismatch', () {
      final input = [
        (
          name: '阿禾',
          assertions: [
            _a(attribute: '籍贯', value: 'B城', chapter: 1, timestamp: 1),
            _a(
              attribute: '籍贯',
              value: 'B城',
              chapter: 5,
              timestamp: 2,
              modality: 'speech',
              speaker: '阿禾',
            ),
          ],
        ),
      ];
      expect(detectSpeechLayerObservations(input), isEmpty);
    });
  });
}
