import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/input_integrity.dart';

void main() {
  const head = '　　第一章 匆匆那年';
  final mid = List.filled(20, '　　雨下了一整夜。').join();
  const tail = '　　他把门关上，屋里只剩一盏灯。';

  test('双指纹都在 ⇒ ok', () {
    final chapter = '$head$mid$tail';
    final v = assessInputIntegrity(
      chapterText: chapter,
      outgoingText: '前言$chapter后记',
    );
    expect(v.measured, isTrue);
    expect(v.ok, isTrue);
    expect(v.missing, isNull);
    expect(v.chapterChars, greaterThan(100));
  });

  test('整章被换成别的文本 ⇒ 两端都缺（本轮观察链那种病）', () {
    final chapter = '$head$mid$tail';
    final v = assessInputIntegrity(
      chapterText: chapter,
      outgoingText: '请诊断本章：《第一章》',
    );
    expect(v.measured, isTrue);
    expect(v.ok, isFalse);
    expect(v.missing, 'head+tail');
    expect(v.describe(), contains('missing(head+tail)'));
  });

  test('只缺尾（被截断）⇒ missing(tail)', () {
    final chapter = '$head$mid$tail';
    final v = assessInputIntegrity(
      chapterText: chapter,
      outgoingText: '$head$mid',
    );
    expect(v.missing, 'tail');
  });

  test('没给正文 ⇒ 未测，不许读成通过', () {
    final v = assessInputIntegrity(chapterText: null, outgoingText: '随便');
    expect(v.measured, isFalse);
    expect(v.ok, isFalse);
    expect(v.describe(), contains('skipped'));
  });
}
