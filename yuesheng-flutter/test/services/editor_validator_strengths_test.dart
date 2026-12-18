// ─────────────────────────────────────────────────────────────
// editor_validator_strengths_test — T-20261218-03 AC1 schema 白名单非致命过滤
//
// 钉住 `validateEditorSchema` 对 strengths 的口径：
//   · 合法英文 ID 保留；9 个 canonical 中文名归一为英文 ID；混合列表只留合法项；
//   · trim 后空串/空白忽略；非白名单项丢弃（不进 errors、不升级整轮失败）；
//   · 全非法 / 缺失 / 非 List / 非 String ⇒ 空列表且 valid == true；
//   · 其他字段（overall_impression / intent_confidence 等）校验口径不被放宽。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/dimension_labels.dart';
import 'package:writingcoach/services/editor_validator.dart';

Map<String, dynamic> _observation(String dimension, String name) => {
  'dimension': dimension,
  'dimension_name': name,
  'phenomenon': '主角被动跟随，出现两处',
  'evidence': ['第3段被动反应'],
  'reader_impact': '读者难以代入',
  'observation_visibility': 'subtle',
  'intent_alignment': 'aligned',
};

/// 合法 schema 夹具；[strengths] 为 null 时不落 strengths 键（模拟字段缺失）。
Map<String, dynamic> _raw({Object? strengths}) {
  final raw = <String, dynamic>{
    'possible_intent': '表达情绪',
    'intent_confidence': 'moderate',
    'observations': [
      _observation('character_agency', '角色主动性'),
      _observation('pacing_control', '节奏控制'),
      _observation('dialogue_dynamics', '对话动态'),
    ],
    'overall_impression': '整体有潜力',
    'strengths': strengths,
  };
  if (strengths == null) raw.remove('strengths');
  return raw;
}

void main() {
  group('strengths 白名单非致命过滤（AC1）', () {
    test('合法英文 ID 原样保留', () {
      final result = validateEditorSchema(
        _raw(strengths: ['character_agency', 'pacing_control']),
      );
      expect(result.valid, isTrue);
      expect(result.data!.strengths, ['character_agency', 'pacing_control']);
      expect(result.errors, isEmpty);
    });

    test('canonical 中文名归一为英文 ID', () {
      final result = validateEditorSchema(_raw(strengths: ['角色主动性', '节奏控制']));
      expect(result.valid, isTrue);
      expect(result.data!.strengths, ['character_agency', 'pacing_control']);
    });

    test('9 个 canonical 中文名全部归一为对应英文 ID', () {
      for (final e in kDimensionLabels.entries) {
        final result = validateEditorSchema(_raw(strengths: [e.value]));
        expect(result.valid, isTrue);
        expect(result.data!.strengths, [e.key]);
      }
    });

    test('混合列表只留合法项（英文 ID + 中文名归一，自由文本丢弃）', () {
      final result = validateEditorSchema(
        _raw(
          strengths: [
            'character_agency',
            '意象独特',
            '节奏控制',
            '虚构维度',
            'dialogue_dynamics',
          ],
        ),
      );
      expect(result.valid, isTrue);
      expect(result.data!.strengths, [
        'character_agency',
        'pacing_control',
        'dialogue_dynamics',
      ]);
    });

    test('空串 / 纯空白 trim 后忽略', () {
      final result = validateEditorSchema(
        _raw(strengths: ['', '   ', 'character_agency', '\t']),
      );
      expect(result.valid, isTrue);
      expect(result.data!.strengths, ['character_agency']);
    });

    test('全非法（自由文本 / 非 String）⇒ 空列表且 valid == true，非 String 也计入丢弃', () {
      final result = validateEditorSchema(
        _raw(strengths: ['意象独特', '优点', 123, null]),
      );
      expect(result.valid, isTrue);
      expect(result.data!.strengths, isEmpty);
      expect(result.errors, isEmpty);
      expect(result.errors.where((e) => e.field == 'strengths'), isEmpty);
    });

    test('strengths 缺失 / 非数组 ⇒ 空列表且不产生 strengths 错误', () {
      final missing = validateEditorSchema(_raw());
      expect(missing.valid, isTrue);
      expect(missing.data!.strengths, isEmpty);

      final notList = validateEditorSchema(_raw(strengths: '意象独特'));
      expect(notList.valid, isTrue);
      expect(notList.data!.strengths, isEmpty);

      for (final r in [missing, notList]) {
        expect(
          r.errors.where((e) => e.field == 'strengths'),
          isEmpty,
          reason: 'strengths 问题不得升级为 schema 错误',
        );
      }
    });

    test('非 canonical 中文名不匹配（不建别名表）', () {
      // '人物能动性' 是夹具旧称，不在 kDimensionLabels 九名内 ⇒ 丢弃。
      final result = validateEditorSchema(_raw(strengths: ['人物能动性', '角色立体度']));
      expect(result.valid, isTrue);
      expect(result.data!.strengths, ['character_depth']);
    });
  });

  group('其他字段校验未被放宽（回归）', () {
    test('overall_impression 缺失仍报错', () {
      final raw = _raw(strengths: ['character_agency']);
      raw.remove('overall_impression');
      final result = validateEditorSchema(raw);
      expect(result.valid, isFalse);
      expect(result.errors.any((e) => e.field == 'overall_impression'), isTrue);
    });

    test('intent_confidence 非法值仍报错', () {
      final raw = _raw(strengths: ['character_agency']);
      raw['intent_confidence'] = 'highly';
      final result = validateEditorSchema(raw);
      expect(result.valid, isFalse);
      expect(result.errors.any((e) => e.field == 'intent_confidence'), isTrue);
    });
  });
}
