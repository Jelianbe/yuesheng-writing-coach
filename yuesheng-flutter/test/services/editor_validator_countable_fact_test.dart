// ─────────────────────────────────────────────────────────────
// editor_validator_countable_fact_test — T-20261210-08 判据单元
//
// 剧情层「可数事实」判据（舰长 2026-12-10 定稿）：现象句必须带三类之一——
//   ① 次数（三次 / 两处 / 第五、七章各一次）
//   ② 位置分布（开头 / 中段 / 结尾 / 全章 / 每章）
//   ③ 跨章呼应（第 N 章……）
// 句子级特征（并列句 / 形容词命名 / 分段方式 / 句长）不算，必须挡。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/utils/editor_countable_fact.dart'
    show hasCountableFact;

void main() {
  group('有可数事实（应通过）', () {
    test('次数：阿拉伯数字 + 量词', () {
      expect(hasCountableFact('人物被动出现 3 次'), isTrue);
      expect(hasCountableFact('两处插入说明'), isTrue);
    });

    test('次数：中文数字 + 量词', () {
      expect(hasCountableFact('三次由外部事件推动'), isTrue);
      expect(hasCountableFact('全章出现五个转折点'), isTrue);
    });

    test('位置分布：开篇 / 中段 / 结尾 / 每章', () {
      expect(hasCountableFact('开头两段都在交代城史'), isTrue);
      expect(hasCountableFact('中段推进明显变慢'), isTrue);
      expect(hasCountableFact('结尾没有回收伏笔'), isTrue);
      expect(hasCountableFact('每章都以天气描写收束'), isTrue);
    });

    test('跨章呼应：第 N 章指认', () {
      expect(hasCountableFact('第二次呼应第三章的伏笔'), isTrue);
      expect(hasCountableFact('第五章埋的线索在第八章没动的'), isTrue);
      expect(hasCountableFact('前三章都在同一个场景里打转'), isTrue);
    });
  });

  group('只有句子级特征（应挡住）', () {
    test('并列句 / 形容词 / 分段 / 句长', () {
      expect(hasCountableFact('三个并列句罗列城史'), isTrue, reason: '带数字仍算次数');
      expect(hasCountableFact('用情绪形容词给人物命名'), isFalse);
      expect(hasCountableFact('每句独立成段'), isFalse);
      expect(hasCountableFact('句式偏长、节奏拖沓'), isFalse);
      expect(hasCountableFact('描写堆砌、意象密集'), isFalse);
      expect(hasCountableFact('对话多用短句'), isFalse);
    });

    test('空串 / 仅空白', () {
      expect(hasCountableFact(''), isFalse);
      expect(hasCountableFact('   '), isFalse);
    });
  });
}
