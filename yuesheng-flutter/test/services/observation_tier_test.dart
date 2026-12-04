// ─────────────────────────────────────────────────────────────
// observation_tier 三档归类纯函数测试（批 1）
// 覆盖：watch → keep → style 判定顺序 + 冲突裁决 + 档位编码往返。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/editor_validator.dart';
import 'package:writingcoach/services/observation_tier.dart';

EditorObservation _obs({
  String dimension = 'character_agency',
  String visibility = 'subtle',
  String alignment = 'aligned',
}) => EditorObservation(
  dimension: dimension,
  dimensionName: '人物主动性',
  phenomenon: '现象描述',
  evidence: const ['原文证据'],
  readerImpact: '预计效果描述',
  observationVisibility: visibility,
  intentAlignment: alignment,
);

void main() {
  group('classifyObservationTier 判定顺序 watch → keep → style', () {
    test('intent_alignment == against → watch（需要留意）', () {
      final tier = classifyObservationTier(_obs(alignment: 'against'), const [
        'pacing_control',
      ]);
      expect(tier, ObservationTier.watch);
    });

    test('observation_visibility == pronounced → watch（需要留意）', () {
      final tier = classifyObservationTier(
        _obs(visibility: 'pronounced'),
        const ['character_agency'],
      );
      expect(tier, ObservationTier.watch);
    });

    test('aligned 且 dimension ∈ strengths → keep（值得保留）', () {
      final tier = classifyObservationTier(_obs(), const ['character_agency']);
      expect(tier, ObservationTier.keep);
    });

    test('aligned + subtle + 不在 strengths → style（风格特征）', () {
      final tier = classifyObservationTier(_obs(), const ['pacing_control']);
      expect(tier, ObservationTier.style);
    });

    test('冲突例：aligned + pronounced + 在 strengths 里 → 仍进 watch', () {
      // pronounced 是显著信号，藏进「值得保留」等于替作者说没问题。
      final tier = classifyObservationTier(
        _obs(visibility: 'pronounced'),
        const ['character_agency'],
      );
      expect(tier, ObservationTier.watch);
    });

    test('alignment == unclear → 落 style（其余兜底）', () {
      final tier = classifyObservationTier(_obs(alignment: 'unclear'), const [
        'character_agency',
      ]);
      expect(tier, ObservationTier.style);
    });

    test('strengths 为空 + aligned → style', () {
      final tier = classifyObservationTier(_obs(), const []);
      expect(tier, ObservationTier.style);
    });
  });

  group('档位编码往返', () {
    test('三档 name 编码与解码一致', () {
      for (final tier in ObservationTier.values) {
        expect(observationTierFromCode(observationTierCode(tier)), tier);
      }
    });

    test('非法 / 缺失编码 → null（宽容解析，不抛）', () {
      expect(observationTierFromCode('bogus'), isNull);
      expect(observationTierFromCode(null), isNull);
    });
  });
}
