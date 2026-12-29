import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/range_diagnosis_launcher.dart';

void main() {
  group('isRangeDiagnosisCommand：只接管整句命令', () {
    test('认「诊断」与整本说法', () {
      expect(isRangeDiagnosisCommand('诊断'), isTrue);
      expect(isRangeDiagnosisCommand('  诊断  '), isTrue);
      expect(isRangeDiagnosisCommand('诊断全书'), isTrue);
      expect(isRangeDiagnosisCommand('诊断这本书'), isTrue);
      expect(isRangeDiagnosisCommand('整本诊断'), isTrue);
    });

    test('客套前缀 / 语气后缀 / 「一下」归一化后仍认', () {
      expect(isRangeDiagnosisCommand('帮我诊断一下整本书'), isTrue);
      expect(isRangeDiagnosisCommand('诊断全书吧'), isTrue);
      expect(isRangeDiagnosisCommand('诊断一下整本'), isTrue);
    });

    test('不抢带内容的句子（关键词包含不算命令）', () {
      expect(isRangeDiagnosisCommand('这段诊断说得对吗'), isFalse);
      expect(isRangeDiagnosisCommand('这个诊断卡的依据是什么'), isFalse);
      expect(isRangeDiagnosisCommand('诊断第2章写得怎么样'), isFalse);
      expect(isRangeDiagnosisCommand('看看第2章'), isFalse);
    });

    test('空串与超长句不算命令', () {
      expect(isRangeDiagnosisCommand(''), isFalse);
      expect(isRangeDiagnosisCommand('   '), isFalse);
      expect(isRangeDiagnosisCommand('诊断诊断诊断诊断诊断诊断诊'), isFalse);
    });

    test('带 @ 书引用也要认（真机用户发的就是「@《书名》诊断」）', () {
      expect(isRangeDiagnosisCommand('@《长夜》诊断'), isTrue);
      expect(isRangeDiagnosisCommand('@《长夜》 诊断 全书'), isTrue);
      expect(isRangeDiagnosisCommand('@《长夜》这段诊断说得对吗'), isFalse);
    });
  });

  group('parseRangeDiagnosisCommand：整本 vs 指定章', () {
    test('整本命令 chapterNo 为空', () {
      final cmd = parseRangeDiagnosisCommand('诊断');
      expect(cmd, isNotNull);
      expect(cmd!.isWholeBook, isTrue);
      expect(cmd.chapterNo, isNull);
    });

    test('阿拉伯数字章号：「诊断第2章」「诊断2章」', () {
      expect(parseRangeDiagnosisCommand('诊断第2章')!.chapterNo, 2);
      expect(parseRangeDiagnosisCommand('诊断2章')!.chapterNo, 2);
    });

    test('中文数字章号：「诊断第三章」「帮我诊断一下第十二章」', () {
      expect(parseRangeDiagnosisCommand('诊断第三章')!.chapterNo, 3);
      expect(parseRangeDiagnosisCommand('帮我诊断一下第十二章')!.chapterNo, 12);
      expect(parseRangeDiagnosisCommand('诊断第二十章')!.chapterNo, 20);
    });

    test('带 @ 书引用 + 章号命令：@ 被剥后仍解析出章号', () {
      final cmd = parseRangeDiagnosisCommand('@《长夜》诊断第2章');
      expect(cmd?.chapterNo, 2);
    });

    test('非命令 / 多章并列 / 问句返回 null（不乱猜）', () {
      expect(parseRangeDiagnosisCommand('诊断第一章和第二章'), isNull);
      expect(parseRangeDiagnosisCommand('诊断第零章'), isNull);
      expect(parseRangeDiagnosisCommand('诊断'), isNotNull);
      expect(parseRangeDiagnosisCommand('诊断第2章怎么改'), isNull);
    });
  });
}
