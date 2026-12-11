// ─────────────────────────────────────────────────────────────
// quote_verifier_test — 夹具直接抄两家公开案例（lodge-verbatim / misquote）
//
// 钉住四件事：
//   1. 词/数字边界：`$4.2` 不命中 `$4.25`；`cat` 不命中 `concatenate`；
//   2. 行末连字符两读：`recog-\nnised` 既能被 `recognised` 命中，也能被
//      `recog-nised` 命中；
//   3. 省略号分段：按原序、间隔有界；倒序/编造片段一律不命中；
//   4. 四态与 `misquoteRate` 的算术，短引文跳过不进分母。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/quote_verifier.dart';

void main() {
  group('归一化', () {
    test('全角 ASCII / 全角空格 / 引号 / 破折号折叠', () {
      expect(normalizeForMatch('ＡＢＣ　１２３'), 'ABC 123');
      expect(normalizeForMatch('“她说”'), '"她说"');
      expect(normalizeForMatch('“她说”'), normalizeForMatch('"她说"'));
      expect(normalizeForMatch('甲——乙'), '甲-乙');
      expect(normalizeForMatch('甲\u00AD乙'), '甲乙'); // 软连字符删除
    });

    test('故意不折：带圈数字 / 上标 / 大小写', () {
      expect(normalizeForMatch('①'), '①');
      expect(normalizeForMatch('5²'), '5²');
      expect(normalizeForMatch('AbC'), 'AbC');
    });
  });

  group('词 / 数字边界（lodge-verbatim 案例）', () {
    test(r'$4.2 不命中 $4.25', () {
      expect(checkQuote(r'$4.2', r'价格是 $4.25 一件').inSource, isFalse);
      expect(checkQuote(r'$4.25', r'价格是 $4.25 一件').inSource, isTrue);
    });

    test('2 million 不命中 1/2 million', () {
      expect(
        checkQuote('2 million', 'the 1/2 million budget').inSource,
        isFalse,
      );
    });

    test('cat 不命中 concatenate', () {
      expect(checkQuote('cat', 'concatenate the strings').inSource, isFalse);
    });

    test('中文数字+单位边界：4.2万 不命中 4.25万', () {
      expect(checkQuote('4.2万', '销售额 4.25万元').inSource, isFalse);
      expect(checkQuote('4.25万', '销售额 4.25万元').inSource, isTrue);
    });
  });

  group('行末连字符两读（lodge-verbatim 案例）', () {
    const source = 'we recog-\nnised the pattern';
    test('连写读法命中', () {
      expect(checkQuote('recognised', source).inSource, isTrue);
    });
    test('保留连字符读法也命中', () {
      expect(checkQuote('recog-nised', source).inSource, isTrue);
    });
  });

  group('四态 + 省略号分段', () {
    const chapter =
        '　　雨从卯时下到申时，檐下的水线一直没有断过。'
        '她把退回来的信折成四折，塞进袖口的夹层里，只在转身时说了句"我知道了"。'
        '门房的老周在廊下打盹，铜壶的盖子被风吹得叮当响。';

    test('exact：原文逐字', () {
      final c = checkQuote('把退回来的信折成四折', chapter);
      expect(c.verdict, QuoteVerdict.exact);
      expect(c.span, isNotNull);
    });

    test('sameWords：仅引号/空白差异', () {
      final c = checkQuote('只在转身时说了句“我知道了”', chapter);
      expect(c.verdict, QuoteVerdict.sameWords);
      expect(c.inSource, isTrue);
    });

    test('notFound：编造句', () {
      expect(checkQuote('顾夫人提起旧年婚约', chapter).verdict, QuoteVerdict.notFound);
    });

    test('省略号：片段按原序 + 间隔小 ⇒ 在正文里', () {
      final c = checkQuote('雨从卯时下到申时……铜壶的盖子被风吹得叮当响', chapter);
      expect(c.verdict, QuoteVerdict.sameWords);
      expect(c.segments, 2);
    });

    test('省略号：片段倒序 ⇒ 不命中', () {
      final c = checkQuote('铜壶的盖子被风吹得叮当响……雨从卯时下到申时', chapter);
      expect(c.inSource, isFalse);
    });

    test('省略号：中间藏着「不」不改变判定口径（整段原文比）', () {
      // 「她不肯走……她走了」这类拼句必须判不通过：首段在、后段编
      expect(checkQuote('雨从卯时下到申时……她不肯走', chapter).inSource, isFalse);
    });
  });

  group('短引文跳过（misquote 口径）', () {
    test('< 4 字不进分母，也不算「在正文里」', () {
      final c = checkQuote('铜壶', '门房的铜壶响了一声');
      expect(c.verdict, QuoteVerdict.skipped);
      expect(c.inSource, isFalse);
    });

    test('4 字起参与判定', () {
      expect(checkQuote('铜壶响了一声', '门房的铜壶响了一声').inSource, isTrue);
    });
  });

  group('misquoteRate 算术', () {
    test('(altered + notFound) / quotes；未测为 null', () {
      const src = '她把退回来的信折成四折，塞进袖口的夹层里。';
      final v = verifyQuotes([
        '她把退回来的信折成四折', // exact
        '"她把退回来的信折成四折"', // sameWords（引号差异）
        '她把退回来的信折成五折', // altered / notFound
        '顾夫人提起旧年婚约', // notFound
        '铜壶', // skipped
      ], src);
      expect(v.measured, isTrue);
      expect(v.denominator, 4, reason: '短引文不进分母');
      expect(v.skippedShort, 1);
      expect(v.misquoteRate, closeTo((v.altered + v.notFound) / 4, 1e-9));
    });

    test('无正文：misquoteRate = null（不许读成 0 假阳性）', () {
      final v = verifyQuotes(['她把退回来的信折成四折'], null);
      expect(v.measured, isFalse);
      expect(v.misquoteRate, isNull);
      expect(v.summary, contains('skipped'));
    });
  });
}
