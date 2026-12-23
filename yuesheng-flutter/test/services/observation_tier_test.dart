// ─────────────────────────────────────────────────────────────
// observation_tier 三档归类纯函数测试（批 1）
// 覆盖：watch → keep → style 判定顺序 + 冲突裁决 + 档位编码往返。
//
// 2026-12-10（T-20261207-13 乙案）新增 3 例：
//   · strengths 写「维度中文名」（`dimension_name`）也算同域命中 ⇒ keep
//     （旧数据 / 模型偶发写中文时的宽容匹配；域不一致正是「风格特征恒 1」的口子）
//   · `dimension_name` 为空串时**不得**因空串相等而误判 keep
//   · pronounced 即便 `dimension_name` 命中仍进 watch（冲突裁决不因宽容匹配翻案）
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/services/observation_tier.dart';

EditorObservation _obs({
  String dimension = 'character_agency',
  String dimensionName = '人物主动性',
  String visibility = 'subtle',
  String alignment = 'aligned',
}) => EditorObservation(
  dimension: dimension,
  dimensionName: dimensionName,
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

  group('T-20261207-13 乙案：strengths 与维度 id 同域（含 dimension_name 宽容匹配）', () {
    test('strengths 写维度中文名（dimension_name）⇒ keep（旧数据宽容）', () {
      final tier = classifyObservationTier(_obs(), const ['人物主动性']);
      expect(
        tier,
        ObservationTier.keep,
        reason: '域不一致是「风格特征恒 1」的口子：模型偶发写中文名时也要能命中',
      );
    });

    test('dimension_name 为空串 ⇒ 不得因空串相等而误判 keep', () {
      final tier = classifyObservationTier(_obs(dimensionName: ''), const [
        '',
        'pacing_control',
      ]);
      expect(tier, ObservationTier.style, reason: '空串命中会把「缺字段」伪装成「有长板」，属缺失即伪造');
    });

    test('dimension_name 命中 + pronounced ⇒ 仍 watch（冲突裁决不翻案）', () {
      final tier = classifyObservationTier(
        _obs(visibility: 'pronounced'),
        const ['人物主动性'],
      );
      expect(tier, ObservationTier.watch);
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
