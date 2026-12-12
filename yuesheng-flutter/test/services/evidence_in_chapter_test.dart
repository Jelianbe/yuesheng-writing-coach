// ─────────────────────────────────────────────────────────────
// evidence_in_chapter_test — 共享判据的最小可红集
//
// 判据来历：2026-12-11 观察层 evidence 0/37 可回溯（专名两章正文皆无），
// 而全库只查 evidence「有没有」。本文件钉住四件事：
//   1. 逐字命中（含空白/引号差异）⇒ 通过；
//   2. 编造句 ⇒ 不通过（**这是本判据存在的全部理由**）；
//   3. 无正文 ⇒ 不通过，且读数 `rate == null`（未测 ≠ 0 命中）；
//   4. 空白引文进 `empty`、不进分母。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/evidence_in_chapter.dart';

/// 假想章正文（含全角空格缩进与全角引号，模拟真实稿件）。
const String _chapter =
    '　　第一章 匆年\n'
    '　　雨从卯时下到申时，檐下的水线一直没有断过。'
    '她把那封退回来的信折成四折，塞进袖口的夹层里，'
    '只在转身的时候说了一句“我知道了”。\n'
    '　　门房的老周在廊下打盹，铜壶的盖子被风吹得叮当响。';

void main() {
  group('evidenceInChapter（唯一判据）', () {
    test('逐字命中 ⇒ 通过（含空白折叠差异）', () {
      expect(evidenceInChapter('雨从卯时下到申时，檐下的水线一直没有断过。', _chapter), isTrue);
      // 原稿里是「全角缩进 + 换行」，引文取跨段仍应命中（空白归一化）
      expect(evidenceInChapter('檐下的水线一直没有断过。她把那封退回来的信', _chapter), isTrue);
    });

    test('引号差异不影响命中（“” ↔ "")', () {
      expect(evidenceInChapter('只在转身的时候说了一句"我知道了"', _chapter), isTrue);
      expect(evidenceInChapter('只在转身的时候说了一句“我知道了”', _chapter), isTrue);
    });

    test('编造句 ⇒ 不通过（判据存在的理由）', () {
      expect(evidenceInChapter('顾夫人提起旧年婚约，族规因此松动', _chapter), isFalse);
      expect(evidenceInChapter('她把信烧了', _chapter), isFalse);
    });

    test('短引文（< 4 字）按 misquote 口径跳过：不算「在正文里」', () {
      expect(evidenceInChapter('铜壶', _chapter), isFalse);
      expect(evidenceInChapter('铜壶的盖子被风吹得叮当响', _chapter), isTrue);
    });

    test('无正文 ⇒ 不通过（未测不等于有据）', () {
      expect(evidenceInChapter('铜壶', null), isFalse);
      expect(evidenceInChapter('铜壶', '   '), isFalse);
    });

    test('空白引文 ⇒ 不通过', () {
      expect(evidenceInChapter('', _chapter), isFalse);
      expect(evidenceInChapter(null, _chapter), isFalse);
    });
  });

  group('省略号引文（判定用整段原文）', () {
    test('片段全命中 + 顺序对 + 间隔小 ⇒ 通过', () {
      expect(evidenceInChapter('雨从卯时下到申时……铜壶的盖子被风吹得叮当响', _chapter), isTrue);
    });

    test('片段顺序倒了 ⇒ 不通过（防止把两处无关句拼成一条）', () {
      expect(evidenceInChapter('铜壶的盖子被风吹得叮当响……雨从卯时下到申时', _chapter), isFalse);
    });

    test('有一段是编的 ⇒ 不通过（不许按比例放行）', () {
      expect(evidenceInChapter('雨从卯时下到申时……族规因此松动', _chapter), isFalse);
    });
  });

  group('④ 入参层 · 整章双指纹', () {
    test('指纹取首 20 字 + 末 20 字（去空白后）', () {
      final fp = chapterFingerprintOf(_chapter);
      expect(fp.head.length, kChapterFingerprintChars);
      expect(fp.tail.length, kChapterFingerprintChars);
      expect(fp.head.startsWith('第一章匆年'), isTrue);
    });

    test('整章进 prompt ⇒ 双指纹都在；被裁掉尾巴 ⇒ 报 tail', () {
      final fp = chapterFingerprintOf(_chapter);
      expect(fp.bothPresentIn(_chapter), isTrue);
      expect(fp.missingIn(_chapter.substring(0, 40)), 'tail');
    });

    test('只送用户那句话 ⇒ 双指纹皆缺（本轮真模型实测形态）', () {
      final fp = chapterFingerprintOf(_chapter);
      expect(fp.missingIn('请诊断本章：《第一章》'), 'head+tail');
    });
  });

  group('sliceCompare（A 版切片回比）', () {
    test('编串长句 ⇒ notFound，inSource=false', () {
      final r = sliceCompare('顾夫人提起旧年婚约，族规因此松动', _chapter);
      expect(r.verdict, SliceVerdict.notFound);
      expect(r.inSource, isFalse);
    });

    test('真引文（逐字 / 归一化命中）⇒ exact 或 sameWords，inSource=true', () {
      final exact = sliceCompare('雨从卯时下到申时，檐下的水线一直没有断过。', _chapter);
      expect(exact.verdict, SliceVerdict.exact);
      expect(exact.inSource, isTrue);
      // 引号全半角差异：归一化后命中 ⇒ sameWords。
      final norm = sliceCompare('只在转身的时候说了一句"我知道了"', _chapter);
      expect(norm.verdict, SliceVerdict.sameWords);
      expect(norm.inSource, isTrue);
    });

    test('<4 字短引文 ⇒ skipped', () {
      final r = sliceCompare('铜壶', _chapter);
      expect(r.verdict, SliceVerdict.skipped);
      expect(r.inSource, isFalse);
    });

    test('无正文（null / 空白）⇒ untested，不下编造结论', () {
      expect(sliceCompare('雨从卯时下到申时', null).verdict, SliceVerdict.untested);
      expect(sliceCompare('雨从卯时下到申时', '   ').verdict, SliceVerdict.untested);
      expect(sliceCompare('雨从卯时下到申时', null).inSource, isFalse);
    });

    test('引文空白 ⇒ skipped', () {
      expect(sliceCompare('  ', _chapter).verdict, SliceVerdict.skipped);
      expect(sliceCompare(null, _chapter).verdict, SliceVerdict.skipped);
    });
  });

  group('measureEvidenceHitRate（读数口径）', () {
    test('有正文：命中率按分母算，空白进 empty 不进分母', () {
      final r = measureEvidenceHitRate([
        '雨从卯时下到申时，檐下的水线一直没有断过。',
        '顾夫人提起旧年婚约',
        '  ',
      ], _chapter);
      expect(r.measured, isTrue);
      expect(r.total, 2);
      expect(r.hit, 1);
      expect(r.empty, 1);
      expect(r.rate, 0.5);
    });

    test('无正文：measured=false、rate=null（不许读成 0 命中）', () {
      final r = measureEvidenceHitRate(['雨从卯时下到申时'], null);
      expect(r.measured, isFalse);
      expect(r.rate, isNull);
      expect(r.summary, contains(kEvidenceGateNoSource));
    });

    test('一条都没有：rate=null（无引文不是 0 命中）', () {
      final r = measureEvidenceHitRate(const [], _chapter);
      expect(r.total, 0);
      expect(r.rate, isNull);
    });
  });
}
