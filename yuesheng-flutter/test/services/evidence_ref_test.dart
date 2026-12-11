// ─────────────────────────────────────────────────────────────
// evidence_ref_test — 来源绑定（`evidence {source, span}`）判据的自测
//
// 口径：本章优先 → 设定 → 无据；span 由本地折叠坐标算出（不信模型自报）；
// 混源 ⇒ outline；真 not_found ⇒ 整组 none；短引文跳过单列、不否决整组
// （`EvidenceAttribution`，2026-12-11 甲案·严格版）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/evidence_ref.dart';
import 'package:writingcoach/services/quote_verifier.dart';

const String _chapter =
    '雨夜，主角独自走在长街上，灯笼一盏盏灭了下去。'
    '他在巷口停了很久，最后推门进了茶楼。';

const String _outline =
    '设定：苏晚是本城顾家的养女；族规规定外人不得入祠；'
    '婚约一事由门房代传。';

void main() {
  group('foldWithOffsets（坐标反查）', () {
    test('与 normalizeForMatch 同一张折叠表（空白 / 全角 / 破折号 / 引号）', () {
      const fixtures = [
        '甲——乙',
        '甲- 乙',
        '他 说 ： “走 吧”',
        '\u00A0前\u3000后',
        'recog-\nnised',
        'ＡＢＣ　１２３',
      ];
      for (final f in fixtures) {
        final folded = foldWithOffsets(f);
        expect(folded.text, normalizeForMatch(f), reason: '同折失败: $f');
        expect(folded.starts.length, folded.text.length);
        expect(folded.ends.length, folded.text.length);
      }
    });

    test('折号串折叠成一个字符，但 span 覆盖整段折号', () {
      const src = '甲——乙';
      final folded = foldWithOffsets(src);
      final at = folded.text.indexOf('-');
      final span = folded.spanOf(at, 1);
      expect(span[0], 1);
      expect(span[1], 3, reason: '两个 em dash 都要被 span 覆盖');
    });

    test('空白串折叠成一个空格，span 覆盖整段空白', () {
      const src = '前 \u3000 后';
      final folded = foldWithOffsets(src);
      final at = folded.text.indexOf(' ');
      final span = folded.spanOf(at, 1);
      expect(span[0], 1);
      expect(span[1], 4);
    });
  });

  group('locateEvidence（来源判定）', () {
    test('本章逐字 ⇒ source=chapter，span 落在本章原文', () {
      const quote = '他在巷口停了很久';
      final ref = locateEvidence(
        quote,
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(ref.source, EvidenceSource.chapter);
      expect(ref.verdict, QuoteVerdict.exact);
      expect(ref.span, isNotNull);
      final span = ref.span!;
      expect(_chapter.substring(span[0], span[1]), quote);
    });

    test('仅标点/全半角差异（sameWords）⇒ 仍算 chapter，且 span 可反查原文', () {
      // 原文用全角逗号 `，`，引文用 ASCII `,`：归一化后一致 ⇒ sameWords
      const quote = '他在巷口停了很久,最后推门进了茶楼。';
      final ref = locateEvidence(quote, chapterText: _chapter);
      expect(ref.source, EvidenceSource.chapter);
      expect(ref.verdict, QuoteVerdict.sameWords);
      expect(ref.span, isNotNull);
      final span = ref.span!;
      final raw = _chapter.substring(span[0], span[1]);
      expect(raw.contains('他在巷口停了很久'), isTrue);
      expect(raw.contains('最后推门进了茶楼'), isTrue);
    });

    test('只在设定材料里 ⇒ source=outline，span 是设定坐标（不是本章坐标）', () {
      const quote = '族规规定外人不得入祠';
      final ref = locateEvidence(
        quote,
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(ref.source, EvidenceSource.outline);
      final span = ref.span!;
      expect(_outline.substring(span[0], span[1]), quote);
    });

    test('两处都有 ⇒ 本章优先（防设定套话把正文证据判成设定证据）', () {
      const shared = '主角独自走在长街上';
      final ref = locateEvidence(
        shared,
        chapterText: _chapter,
        outlineText: '大纲：主角独自走在长街上，然后进了茶楼。',
      );
      expect(ref.source, EvidenceSource.chapter);
    });

    test('两处都没有 ⇒ none + notFound（测过，才许判编造）', () {
      const quote = '苏晚在祠堂前哭了整夜';
      final ref = locateEvidence(
        quote,
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(ref.source, EvidenceSource.none);
      expect(ref.verdict, QuoteVerdict.notFound);
      expect(ref.span, isNull);
    });

    test('未给任何来源 ⇒ none 但 verdict=null（未测 ≠ 编造）', () {
      const quote = '随便一句引文';
      final ref = locateEvidence(quote);
      expect(ref.source, EvidenceSource.none);
      expect(ref.verdict, isNull);
    });

    test('空引文 ⇒ none（不判、不抛）', () {
      final ref = locateEvidence('   ', chapterText: _chapter);
      expect(ref.source, EvidenceSource.none);
      expect(ref.span, isNull);
    });

    test('短引文（< 4 字）按判据口径跳过 ⇒ 不算有据', () {
      final ref = locateEvidence('茶楼', chapterText: _chapter);
      expect(ref.source, EvidenceSource.none);
      expect(ref.verdict, QuoteVerdict.skipped);
    });
  });

  group('attributeEvidence（整组归属）', () {
    test('全部出自本章 ⇒ chapter（唯一可进剧情层的形态）', () {
      final a = attributeEvidence([
        '他在巷口停了很久',
        '最后推门进了茶楼',
      ], chapterText: _chapter);
      expect(a.source, EvidenceSource.chapter);
      expect(a.chapterBacked, 2);
      expect(a.measured, isTrue);
      expect(a.refs.length, 2);
    });

    test('混源（一条本章 + 一条设定）⇒ outline 整组不进剧情层', () {
      final a = attributeEvidence(
        ['他在巷口停了很久', '族规规定外人不得入祠'],
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(a.source, EvidenceSource.outline);
      expect(a.chapterBacked, 1);
      expect(a.outlineBacked, 1);
    });

    test('任一条无据 ⇒ 整组 none（一条真一条编，读者会把编的当真）', () {
      final a = attributeEvidence([
        '他在巷口停了很久',
        '苏晚在祠堂前哭了整夜',
      ], chapterText: _chapter);
      expect(a.source, EvidenceSource.none);
      expect(a.unsupported, 1);
    });

    test('空证据列表 ⇒ none（有引文才算有据）', () {
      final a = attributeEvidence([], chapterText: _chapter);
      expect(a.source, EvidenceSource.none);
      expect(a.refs, isEmpty);
      expect(a.measured, isTrue);
    });

    test('无正文 ⇒ measured=false（未测不许当「全是编的」）', () {
      final a = attributeEvidence(['任意引文'], chapterText: '  ');
      expect(a.measured, isFalse);
      expect(a.source, EvidenceSource.none);
    });

    // ── 2026-12-11 甲案·严格版（舰长批）：短引文不参与整组否决 ──
    test('①组内 1 条短引文 + 2 条长命中 ⇒ chapter', () {
      final a = attributeEvidence([
        '长街上', // 3 字 ⇒ skipped
        '他在巷口停了很久',
        '最后推门进了茶楼',
      ], chapterText: _chapter);
      expect(a.source, EvidenceSource.chapter);
      expect(a.chapterBacked, 2);
      expect(a.shortSkipped, 1);
      expect(a.unsupported, 0);
    });

    test('②全短引文、零长命中 ⇒ none 且 shortSkipped=2（不是编造）', () {
      final a = attributeEvidence(['长街上', '一盏盏'], chapterText: _chapter);
      expect(a.source, EvidenceSource.none);
      expect(a.shortSkipped, 2);
      expect(a.unsupported, 0);
    });

    test('③1 条 not_found + 2 条命中 ⇒ none（回归：编造仍整组否决）', () {
      final a = attributeEvidence([
        '他在巷口停了很久',
        '最后推门进了茶楼',
        '苏晚在祠堂前哭了整夜',
      ], chapterText: _chapter);
      expect(a.source, EvidenceSource.none);
      expect(a.unsupported, 1);
      expect(a.shortSkipped, 0);
    });
  });

  group('EvidenceRef 序列化', () {
    test('往返：span / source / verdict 不丢', () {
      final ref = locateEvidence('他在巷口停了很久', chapterText: _chapter);
      final back = EvidenceRef.fromJson(ref.toJson());
      expect(back.text, ref.text);
      expect(back.source, EvidenceSource.chapter);
      expect(back.span, ref.span);
      expect(back.verdict, QuoteVerdict.exact);
    });

    test('未知 source 码 ⇒ none（缺失即伪造是纪律债 4，宁可判无据）', () {
      final back = EvidenceRef.fromJson({'text': 'x', 'source': 'weird'});
      expect(back.source, EvidenceSource.none);
    });
  });
}
