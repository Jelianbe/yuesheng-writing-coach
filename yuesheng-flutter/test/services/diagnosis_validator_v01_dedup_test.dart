// ─────────────────────────────────────────────────────────────
// diagnosis_validator_v01_dedup_test — V-01 只记录不改写（2026-12-28 口径切换）
//
// 【口径变更】旧版断言「整段替换为固定降级话术 + 相邻块去重」，该路径已删除。
//   现口径：命中段**原样透传**，cleaned 与入参逐字相等；只逐条记 V-01 fix 供观测，
//   不做相邻去重压缩（fix 条数 = 命中段数）。
//
// 验收判据：
//   1. 正常点评（无教练元语/第二人称/指导语，或叙事特征不足 3 项）⇒ 原样透传、无 V-01；
//   2. 命中组合叙事判据的成段代写 ⇒ 不改写（cleaned 逐字相等、无固定话术），
//      产出 V-01 fix，replacement 带段长与命中项；
//   3. 多段命中 ⇒ 每条各记一条 fix，文本仍原样；
//   4. 护栏：含第二人称 / 指导语的长段不判；空输入不崩。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_validator.dart';

/// 一段命中组合叙事判据的成段代写：动作链 + 场景意象 + 身体细节（≥3 项），
/// 无教练元语、无第二人称、无指导语。
const String _ghostPara =
    '夜风穿过空荡的长廊，他缓缓抬起头，指节因用力而泛白，眼中闪过一丝不易察觉的'
    '决绝，往事如潮水般涌上心头，他知道再也没有回头的余地，脚下青砖在月光下泛着冷光，'
    '远处烛影摇晃，他攥紧拳头一步步走向紧闭的木门。';

void main() {
  group('V-01 只记录不改写', () {
    test('正常点评（短段、无叙事堆砌）⇒ 原样透传、无 V-01', () {
      const input = '这句的镜头感不错，光影交代得很清楚。';
      final r = validateNaturalLanguage(input);
      expect(r.cleaned, input, reason: '正常点评被误伤改写');
      expect(r.cleaned.length, input.length);
      expect(r.fixes.any((f) => f.type == 'V-01'), isFalse);
    });

    test('长段点评含教练元话语 ⇒ 原样透传、无 V-01', () {
      const input =
          '这一段的人物动机可以再明确一点，读者目前还看不出他为什么生气，'
          '因为他的反应来得太突兀，情绪转变缺少铺垫，需要补一个内心动摇的细节。';
      final r = validateNaturalLanguage(input);
      expect(r.cleaned, input);
      expect(r.fixes.any((f) => f.type == 'V-01'), isFalse);
    });

    test('命中叙事判据的代写段 ⇒ 不被替换，cleaned 逐字相等', () {
      final r = validateNaturalLanguage(_ghostPara);
      expect(r.cleaned, _ghostPara, reason: '代写段被整段改写');
      expect(r.cleaned.length, _ghostPara.length);
      expect(r.cleaned.contains('我不替你落笔'), isFalse);
      final v01 = r.fixes.where((f) => f.type == 'V-01').toList();
      expect(v01, hasLength(1), reason: '应记 1 条 V-01 fix');
      expect(v01.first.replacement, contains('len=${_ghostPara.length}'));
      expect(v01.first.replacement, contains('hits='));
      expect(v01.first.original, isNotEmpty);
    });

    test('两段命中 ⇒ 各记一条 fix，文本仍原样（不做相邻去重）', () {
      final input = '$_ghostPara\n$_ghostPara';
      final r = validateNaturalLanguage(input);
      expect(r.cleaned, input, reason: '文本被改动');
      final v01 = r.fixes.where((f) => f.type == 'V-01').toList();
      expect(v01, hasLength(2), reason: '两段命中应各记一条，观测不压缩');
    });

    test('护栏：含第二人称「你」的长段 ⇒ 不判', () {
      const input =
          '你笔下的夜风穿过空荡长廊，他缓缓抬头，指节泛白，眼中闪过决绝，'
          '青砖在月光下泛光，往事如潮水涌上心头，他再也没有回头的余地。';
      final r = validateNaturalLanguage(input);
      expect(r.cleaned, input);
      expect(r.fixes.any((f) => f.type == 'V-01'), isFalse);
    });

    test('护栏：含指导语「建议」的长段 ⇒ 不判', () {
      const input =
          '他缓缓抬起头，指节泛白，眼中闪过决绝，青砖在月光下泛光，往事涌上心头；'
          '这里建议再补一处动作，让场景意象更落地，读者才跟得上他的决定。';
      final r = validateNaturalLanguage(input);
      expect(r.cleaned, input);
      expect(r.fixes.any((f) => f.type == 'V-01'), isFalse);
    });

    test('空输入 / 单空白行 ⇒ 不崩、不产生 fix', () {
      for (final input in <String>['', ' ', '\n', '\n\n']) {
        final r = validateNaturalLanguage(input);
        expect(r.cleaned, input);
        expect(r.fixes.any((f) => f.type == 'V-01'), isFalse);
      }
    });
  });
}
