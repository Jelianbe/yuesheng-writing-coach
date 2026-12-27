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

    test('不抢带内容的句子（关键词包含不算命令）', () {
      expect(isRangeDiagnosisCommand('这段诊断说得对吗'), isFalse);
      expect(isRangeDiagnosisCommand('帮我诊断一下第三章'), isFalse);
      expect(isRangeDiagnosisCommand('这个诊断卡的依据是什么'), isFalse);
    });

    test('空串与超长句不算命令', () {
      expect(isRangeDiagnosisCommand(''), isFalse);
      expect(isRangeDiagnosisCommand('   '), isFalse);
      expect(isRangeDiagnosisCommand('诊断诊断诊断诊断诊断诊断诊'), isFalse);
    });

    test('只差一个字（诊断全书吧）不算——宁可不接管', () {
      expect(isRangeDiagnosisCommand('诊断全书吧'), isFalse);
    });

    test('带 @ 书引用也要认（真机用户发的就是「@《书名》诊断」）', () {
      expect(isRangeDiagnosisCommand('@《长夜》诊断'), isTrue);
      expect(isRangeDiagnosisCommand('@《长夜》 诊断 全书'), isTrue);
      expect(isRangeDiagnosisCommand('@《长夜》这段诊断说得对吗'), isFalse);
    });
  });
}
