// ─────────────────────────────────────────────────────────────
// support_verdict 用例（`T-20261211 队列5` 结论↔证据支撑判定）
//
// 覆盖：三态分明（未测 / 撑住 / 撑不住）、中文数字与阿拉伯数字互认、序数前缀
// 归一、多引文拼合、约数不猜、以及「支撑率只算测过的」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/editor_countable_fact.dart';
import 'package:writingcoach/services/support_verdict.dart';

void main() {
  group('三态', () {
    test('无引文 ⇒ notMeasured（没引文不是「撑不住」）', () {
      final j = judgeSupport(claim: '主角第3次回望旧院', evidence: const []);
      expect(j.verdict, SupportVerdict.notMeasured);
      expect(j.unsupportedFacts, isEmpty);
    });

    test('引文全空白 ⇒ notMeasured', () {
      final j = judgeSupport(claim: '主角第3次回望旧院', evidence: const ['  ', '']);
      expect(j.verdict, SupportVerdict.notMeasured);
    });

    test('现象句无可数事实 ⇒ notMeasured（本层不判，不替可数闸下结论）', () {
      final j = judgeSupport(claim: '主角的情绪转折生硬', evidence: const ['他站着没动。']);
      expect(j.verdict, SupportVerdict.notMeasured);
      expect(countableFactTokens('主角的情绪转折生硬'), isEmpty);
    });

    test('全部事实词都在引文里 ⇒ supported', () {
      final j = judgeSupport(
        claim: '第3次推进都在开头交代，写法重复',
        evidence: const ['第3次推进同样在开头交代一句了事。'],
      );
      expect(j.verdict, SupportVerdict.supported);
      expect(j.unsupportedFacts, isEmpty);
    });

    test('有一条事实词在引文里找不到 ⇒ weak，并回报缺哪条', () {
      final j = judgeSupport(
        claim: '结尾处的第3次推进仍旧重复',
        evidence: const ['第3次推进仍旧重复。'],
      );
      expect(j.verdict, SupportVerdict.weak);
      expect(j.unsupportedFacts, contains('结尾'));
    });
  });

  group('数字口径', () {
    test('中文数字与阿拉伯数字互认（三次 = 3 次）', () {
      final j = judgeSupport(
        claim: '三次试探都无功而返',
        evidence: const ['他试了 3 次，没结果。'],
      );
      expect(j.verdict, SupportVerdict.supported);
    });

    test('序数前缀归一（第三次 = 3 次）', () {
      final j = judgeSupport(claim: '第三次碰壁', evidence: const ['试了 3 次，次次碰壁。']);
      expect(j.verdict, SupportVerdict.supported);
    });

    test('两位数与百位中文数字可折算（二十三次 / 一百二十三次）', () {
      expect(parseChineseNumeral('二十三'), 23);
      expect(parseChineseNumeral('十'), 10);
      expect(parseChineseNumeral('一百二十三'), 123);
      expect(foldNumeralsToDigits('共二十三处'), '共23处');
      final j = judgeSupport(
        claim: '二十三次重复用词',
        evidence: const ['统计得 23 次重复。'],
      );
      expect(j.verdict, SupportVerdict.supported);
    });

    test('跨章呼应数字互认（第5章 = 第五章）', () {
      final j = judgeSupport(
        claim: '与第5章的设定相冲',
        evidence: const ['第五章写的是另一回事。'],
      );
      expect(j.verdict, SupportVerdict.supported);
    });

    test('约数不折算（七八次 原样比较，不猜成 7 或 8）', () {
      expect(parseChineseNumeral('七八'), isNull);
      final j = judgeSupport(claim: '七八次转折都靠巧合', evidence: const ['七次转折都靠巧合。']);
      expect(j.verdict, SupportVerdict.weak);
      expect(j.unsupportedFacts, contains('七八次'));
    });
  });

  group('多引文拼合', () {
    test('两条引文各带一条事实 ⇒ 合起来撑住', () {
      final j = judgeSupport(
        claim: '第2次冲突放在中段，第3次放在结尾',
        evidence: const ['第2次冲突发生在中段。', '第3次冲突压到结尾了。'],
      );
      expect(j.verdict, SupportVerdict.supported);
    });

    test('跨条引文缺一条 ⇒ weak', () {
      final j = judgeSupport(
        claim: '第2次冲突放在中段，第3次放在结尾',
        evidence: const ['第2次冲突发生在中段。', '后面又闹了一场。'],
      );
      expect(j.verdict, SupportVerdict.weak);
      expect(j.unsupportedFacts, containsAll(<String>['第3次', '结尾']));
    });
  });

  group('支撑率', () {
    test('只算测过的那部分（未测不进分母）', () {
      final rate = SupportRate.of(const [
        SupportJudgement(verdict: SupportVerdict.supported),
        SupportJudgement(verdict: SupportVerdict.supported),
        SupportJudgement(
          verdict: SupportVerdict.weak,
          unsupportedFacts: ['结尾'],
        ),
        SupportJudgement(verdict: SupportVerdict.notMeasured),
        SupportJudgement(verdict: SupportVerdict.notMeasured),
      ]);
      expect(rate.measured, 3);
      expect(rate.supported, 2);
      expect(rate.weak, 1);
      expect(rate.rate, closeTo(2 / 3, 1e-9));
      expect(rate.summary, contains('support 2/3='));
    });

    test('全未测 ⇒ rate 为 null，不报 0%', () {
      final rate = SupportRate.of(const [
        SupportJudgement(verdict: SupportVerdict.notMeasured),
      ]);
      expect(rate.rate, isNull);
      expect(rate.summary, contains('n/a'));
    });
  });

  group('G-06 支撑判定回正文', () {
    test('引文只存在于编串里 ⇒ 不判 supported（过滤后无正文引文）', () {
      final j = judgeSupport(
        claim: '第3次冲突放在结尾，出现两处',
        evidence: const ['宗祠前跪了一整夜，第3次冲突压到结尾。'],
        chapterText: '雨夜主角独自走在长街上，雨一直下到后半夜。',
      );
      expect(j.verdict, isNot(SupportVerdict.supported));
    });

    test('引文逐字落在正文里 ⇒ 仍按事实词自洽判 supported', () {
      final j = judgeSupport(
        claim: '第3次推进都在开头交代，写法重复',
        evidence: const ['第3次推进同样在开头交代一句了事'],
        chapterText: '第3次推进同样在开头交代一句了事。雨一直下到后半夜。',
      );
      expect(j.verdict, SupportVerdict.supported);
    });
  });

  test('与可数闸同源：放行的口径与核对的口径是同一组正则', () {
    const claim = '开头第1段到第3段全是交代';
    expect(hasCountableFact(claim), isTrue);
    expect(countableFactTokens(claim), isNotEmpty);
  });
}
