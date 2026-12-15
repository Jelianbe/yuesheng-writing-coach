// ─────────────────────────────────────────────────────────────
// t20261215_05_g18_quote_marking_test — G-18 引文标记落库 · 最小可红集
//
// 判据能变红的清单（实现被破坏时对应用例必须红）：
//   1. 逐字命中 ⇒ exact / verified=true，未命中键整键缺省；
//   2. 仅全角 / 标点差异 ⇒ same_words / verified=true；
//   3. 近似改词 ⇒ altered / verified=false，进 unverified_quotes；
//   4. 正文无此串 ⇒ not_found / verified=false；
//   5. 短引文（<4 字）⇒ 无明细、skipped_short+1、不进分母；
//   6. 基准为 null ⇒ 三键全无（未测 ≠ 全假）；
//   7. 省略号两段、一段命中一段不中 ⇒ 条目 not_found，segments 两段；
//   8. 多条 evidence 一条不中 ⇒ 明细条数对齐，index 对得回原下标；
//   9. 同一引文重复不中 ⇒ unverified_quotes 不去重，保留两条；
//  10. evidence 数组与其它既有键零改动；
//  11. 脏形态容错（evidence 非 List / 元素 Map·数字 / syndrome 非 Map）⇒ 不抛异常；
//  12. 两源闸：无参 ⇒ null；chapterContent 空回落 chapterFullText；双非空取 chapter；
//  13. 读侧 helper 三态：键缺 null / 全 true true / 含 false false；缺键空列表。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/syndrome_quote_marking.dart';

/// 假想章正文（含全角引号，模拟真实稿件）。
const String _chapter =
    '第一章 匆年\n'
    '雨从卯时下到申时，檐下的水线一直没有断过。'
    '她把那封退回来的信折成四折，塞进袖口的夹层里，'
    '只在转身的时候说了一句“我知道了”。\n'
    '门房的老周在廊下打盹，铜壶的盖子被风吹得叮当响。';

/// 逐字命中（Q1）。
const String _qExact = '雨从卯时下到申时，檐下的水线一直没有断过。';

/// 仅标点 / 全角差异（Q2）：原稿是全角引号，引文取 ASCII 引号。
const String _qSameWords = '只在转身的时候说了一句"我知道了"';

/// 近似改词（Q3）：四折 → 三折，其余逐字。
const String _qAltered = '她把那封退回来的信折成三折，塞进袖口的夹层里';

/// 编造句（Q4 / Q8 / Q9）：正文无此串。
const String _qNotFound = '顾夫人提起旧年婚约，族规因此松动';

Map<String, dynamic> _syndrome({
  required String id,
  required List<String> evidence,
  String name = '错题',
  String severity = 'L2',
}) {
  return <String, dynamic>{
    'syndrome_id': id,
    'name': name,
    'severity': severity,
    'evidence': evidence,
    'explanation': '既有解释，标记后不得改动',
  };
}

void main() {
  group('Q1 逐字命中 ⇒ exact / verified=true，未命中键缺省', () {
    test('明细 state=exact、verified=true，unverified_quotes 整键缺省', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P001', evidence: [_qExact]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final s = marked.single;
      final detail = s['evidence_verification'] as List;
      expect(detail.length, 1);
      expect(detail.single['index'], 0);
      expect(detail.single['state'], 'exact');
      expect(detail.single['verified'], isTrue);
      expect(
        detail.single['chars'],
        _qExact.replaceAll(RegExp(r'\s'), '').length,
      );
      expect(detail.single['segments'], isNull);
      expect(s.containsKey('unverified_quotes'), isFalse);

      final qv = s['quote_verification'] as Map;
      expect(qv['version'], 1);
      expect(qv['source'], 'chapter');
      expect(qv['basis_chars'], _chapter.replaceAll(RegExp(r'\s'), '').length);
      expect(qv['skipped_short'], 0);
    });
  });

  group('Q2 仅全角 / 标点差异 ⇒ same_words / verified=true', () {
    test('归一化后命中，verified=true', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P002', evidence: [_qSameWords]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final detail = marked.single['evidence_verification'] as List;
      expect(detail.single['state'], 'same_words');
      expect(detail.single['verified'], isTrue);
      expect(marked.single.containsKey('unverified_quotes'), isFalse);
    });
  });

  group('Q3 近似改词 ⇒ altered / verified=false，进 unverified_quotes', () {
    test('明细 altered、verified=false，原文串进未命中列表', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P003', evidence: [_qAltered]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final s = marked.single;
      final detail = s['evidence_verification'] as List;
      expect(detail.single['state'], 'altered');
      expect(detail.single['verified'], isFalse);
      final unverified = s['unverified_quotes'] as List;
      expect(unverified, [_qAltered]);
    });
  });

  group('Q4 正文无此串 ⇒ not_found / verified=false', () {
    test('编造句 not_found 且进 unverified_quotes', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P004', evidence: [_qNotFound]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final s = marked.single;
      final detail = s['evidence_verification'] as List;
      expect(detail.single['state'], 'not_found');
      expect(detail.single['verified'], isFalse);
      expect(s['unverified_quotes'], [_qNotFound]);
    });
  });

  group('Q5 短引文（<4 字）⇒ 无明细、skipped_short=1、不进分母', () {
    test('不写条目明细，不计 verified，skipped_short 计数', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P005', evidence: ['铜壶的']),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final s = marked.single;
      expect(s['evidence_verification'], isEmpty);
      expect(s.containsKey('unverified_quotes'), isFalse);
      final qv = s['quote_verification'] as Map;
      expect(qv['skipped_short'], 1);
      // 短引文不进分母：明细为空，不得出现 true 判定。
      expect(isVerified(s), isNull);
    });
  });

  group('Q6 基准为 null ⇒ 三键全无（未测 ≠ 全假）', () {
    test('无正文时不写任何新键，也不把全部引文标 false', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P006', evidence: [_qExact, _qNotFound]),
      ];
      final marked = markQuoteVerification(syndromes, null);

      final s = marked.single;
      expect(s.containsKey('evidence_verification'), isFalse);
      expect(s.containsKey('unverified_quotes'), isFalse);
      expect(s.containsKey('quote_verification'), isFalse);
    });

    test('基准为纯空白 ⇒ 同 null，三键全无', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P006b', evidence: [_qExact]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        const QuoteBasis(text: '   \n\t ', source: QuoteBasisSource.chapter),
      );
      expect(marked.single.containsKey('evidence_verification'), isFalse);
    });
  });

  group('Q7 省略号两段、一段命中一段不中', () {
    test('条目 not_found / verified=false，segments 两段且各报态', () {
      const quote = '雨从卯时下到申时……族规因此松动';
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P007', evidence: [quote]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final detail = marked.single['evidence_verification'] as List;
      expect(detail.single['state'], 'not_found');
      expect(detail.single['verified'], isFalse);
      final segments = detail.single['segments'] as List;
      expect(segments.length, 2);
      expect((segments[0] as Map)['state'], 'exact');
      expect((segments[1] as Map)['state'], 'not_found');
    });
  });

  group('Q8 3 条 evidence 一条不中 ⇒ 明细 3 条、未命中 1 条、index 对回原下标', () {
    test('明细条数与 evidence 对齐，未命中条目下标 = 原 evidence 下标', () {
      final evidence = [_qExact, _qSameWords, _qNotFound];
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P008', evidence: evidence),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final s = marked.single;
      final detail = s['evidence_verification'] as List;
      expect(detail.length, 3);
      expect((detail[0] as Map)['index'], 0);
      expect((detail[1] as Map)['index'], 1);
      expect((detail[2] as Map)['index'], 2);
      final unverified = s['unverified_quotes'] as List;
      expect(unverified.length, 1);
      expect(unverified.single, evidence[2]);
    });
  });

  group('Q9 同一引文重复出现且不中 ⇒ 不去重，保留两条', () {
    test('unverified_quotes 两条且串相同（便于下标对账）', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P009', evidence: [_qNotFound, _qNotFound]),
      ];
      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      final unverified = marked.single['unverified_quotes'] as List;
      expect(unverified.length, 2);
      expect(unverified[0], _qNotFound);
      expect(unverified[1], _qNotFound);
    });
  });

  group('Q10 evidence 数组与既有键零改动', () {
    test('标记前后 evidence 序列、syndrome_id/name/severity/explanation 不变', () {
      final syndromes = <Map<String, dynamic>>[
        _syndrome(id: 'P010', evidence: [_qExact, _qNotFound]),
        _syndrome(
          id: 'P011',
          name: '另一题',
          severity: 'L1',
          evidence: [_qSameWords],
        ),
      ];
      final originals = syndromes
          .map((s) => Map<String, dynamic>.from(s))
          .toList();

      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      // 输入原映射零改动：标记后 originals 仍无三个新键。
      for (final o in originals) {
        expect(o.containsKey('evidence_verification'), isFalse);
        expect(o.containsKey('unverified_quotes'), isFalse);
        expect(o.containsKey('quote_verification'), isFalse);
      }

      for (var i = 0; i < marked.length; i++) {
        expect(marked[i]['evidence'], originals[i]['evidence']);
        expect(marked[i]['syndrome_id'], originals[i]['syndrome_id']);
        expect(marked[i]['name'], originals[i]['name']);
        expect(marked[i]['severity'], originals[i]['severity']);
        expect(marked[i]['explanation'], originals[i]['explanation']);
      }
      // evidence 序列与输入逐字一致（深比较 JSON）。
      expect(
        jsonEncode(marked.map((s) => s['evidence']).toList()),
        jsonEncode(originals.map((s) => s['evidence']).toList()),
      );
    });
  });

  group('Q11 脏形态容错：不抛异常，合法条目照常标记', () {
    test('evidence 非 List / 元素 Map·数字均跳过不崩，合法引文照常标记', () {
      final syndromes = <Map<String, dynamic>>[
        // evidence 不是 List ⇒ 该症候跳过，不写新键。
        <String, dynamic>{'syndrome_id': 'P012', 'evidence': '不是列表'},
        // 元素为 Map / 数字 ⇒ 跳过；合法引文照常标记。
        <String, dynamic>{
          'syndrome_id': 'P013',
          'evidence': [
            <String, dynamic>{'x': 1},
            42,
            _qExact,
          ],
        },
      ];
      // 注：「syndrome 非 Map」分支在 Dart 声名下无法经类型化公开 API 构造
      // （List<Map> 不接受非 Map 元素，`as` / `.cast()` 均在访问时抛），
      // 服务内 guard 按 §二.10 保留，防模型脏形态 / 损坏镜像；此处不做字符串探测。

      late List<Map<String, dynamic>> marked;
      expect(
        () => marked = markQuoteVerification(
          syndromes,
          QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
        ),
        returnsNormally,
      );

      final a = marked[0];
      expect(a.containsKey('evidence_verification'), isFalse);
      final b = marked[1];
      final detail = b['evidence_verification'] as List;
      expect(detail.length, 1);
      expect(detail.single['state'], 'exact');
      expect(detail.single['verified'], isTrue);
    });

    test('evidence 缺失 / 全空串 / 全非 String ⇒ 三键全无（无可用引文不标）', () {
      final syndromes = <Map<String, dynamic>>[
        // 缺 evidence 键。
        <String, dynamic>{'syndrome_id': 'P013a'},
        // 元素全是空串 / 纯空白。
        <String, dynamic>{
          'syndrome_id': 'P013b',
          'evidence': ['', '   ', '\n\t'],
        },
        // 元素全非 String。
        <String, dynamic>{
          'syndrome_id': 'P013c',
          'evidence': [
            <String, dynamic>{'x': 1},
            42,
            true,
          ],
        },
      ];

      final marked = markQuoteVerification(
        syndromes,
        QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter),
      );

      for (final s in marked) {
        expect(s.containsKey('evidence_verification'), isFalse);
        expect(s.containsKey('unverified_quotes'), isFalse);
        expect(s.containsKey('quote_verification'), isFalse);
      }
    });
  });

  group('Q12 两源闸（只收 chapterContent / chapterFullText，不收用户提示词 content）', () {
    test('无参 ⇒ null', () {
      expect(quoteBasisFromSources(), isNull);
    });

    test('chapterContent 空 + chapterFullText 非空 ⇒ source=chapter_full', () {
      final basis = quoteBasisFromSources(
        chapterContent: '   ',
        chapterFullText: _chapter,
      );
      expect(basis, isNotNull);
      expect(basis!.source, QuoteBasisSource.chapterFull);
      expect(basis.text, _chapter);
    });

    test('两者都非空 ⇒ 优先 chapter', () {
      final basis = quoteBasisFromSources(
        chapterContent: _chapter,
        chapterFullText: '整章全文',
      );
      expect(basis, isNotNull);
      expect(basis!.source, QuoteBasisSource.chapter);
    });

    test('两者都空白 ⇒ null', () {
      expect(
        quoteBasisFromSources(chapterContent: '', chapterFullText: '  '),
        isNull,
      );
    });
  });

  group('Q13 读侧 helper 三态', () {
    test('键缺 ⇒ isVerified=null；unverifiedQuotesOf 键缺 ⇒ 空列表', () {
      final bare = _syndrome(id: 'P014', evidence: [_qExact]);
      expect(isVerified(bare), isNull);
      expect(unverifiedQuotesOf(bare), isEmpty);
    });

    test('全 true ⇒ true；含 false ⇒ false', () {
      final allTrue = _syndrome(id: 'P015', evidence: [_qExact, _qSameWords]);
      final r1 = markQuoteVerification([
        allTrue,
      ], QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter));
      expect(isVerified(r1.single), isTrue);

      final mixed = _syndrome(id: 'P016', evidence: [_qExact, _qNotFound]);
      final r2 = markQuoteVerification([
        mixed,
      ], QuoteBasis(text: _chapter, source: QuoteBasisSource.chapter));
      expect(isVerified(r2.single), isFalse);
      expect(unverifiedQuotesOf(r2.single), [_qNotFound]);
    });
  });
}
