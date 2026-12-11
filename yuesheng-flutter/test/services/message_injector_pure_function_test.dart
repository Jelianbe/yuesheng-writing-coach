// ─────────────────────────────────────────────────────────────
// C1-5 第 0 步：MessageInjector 纯函数边界用例
//
// 被测：parseSyndromeOrdinalList / parseOrdinalNumber（message_injector.dart
// 顶层纯函数，无仓储依赖）。断言口径 golden：钉当前行为，不迁就「我认为应该」。
//
// 既有覆盖：c116_user_focus_resolution_test.dart 已覆盖清单解析的逐行命中 /
// 顿号分隔 / null 空串；本文件补边界：越界序号、重复序号、非法序号与非 P 码行。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/message_injector.dart';

void main() {
  group('parseSyndromeOrdinalList · 编号清单解析边界', () {
    test('null / 空串 / 纯空白 → 空映射', () {
      expect(parseSyndromeOrdinalList(null), isEmpty);
      expect(parseSyndromeOrdinalList(''), isEmpty);
      expect(parseSyndromeOrdinalList('   \n\t '), isEmpty);
    });

    test('清单仅 3 条：序号键只覆盖 1..3，越界序号无映射', () {
      const text = '''
本次识别出 3 个症候：
1. [P005] 句式节奏单一——连续多句同结构
2. [P009] 对话疲劳——对话灌水无潜台词
3. [P001] 情绪标签化——空评价词盖章
你想先动哪一个？''';
      final map = parseSyndromeOrdinalList(text);

      // 锁（纯函数支）：清单内序号逐行落映射。
      expect(map[1], 'P005');
      expect(map[2], 'P009');
      expect(map[3], 'P001');
      // 锁（纯函数支）：越界序号（>3 / =0）在映射里不存在，调用方按越界处理。
      expect(map.containsKey(99), isFalse);
      expect(map[99], isNull);
      expect(map.containsKey(0), isFalse);
      expect(map[0], isNull);
    });

    test('重复序号：后出现的行覆盖先出现的行（last wins）', () {
      const text = '''
1. [P005] 句式节奏单一
1. [P009] 对话疲劳
''';
      final map = parseSyndromeOrdinalList(text);

      // 锁（纯函数支）：同一序号两行时，后者覆盖前者（Map 赋值语义，不改写）。
      expect(map[1], 'P009');
      expect(map.length, 1);
    });

    test('非法序号（0 / 非正整数）与非 P 码行被跳过', () {
      const text = '''
0. [P005] 零序号行
1. [X005] 非 P 码行
2. [P009] 合法行
''';
      final map = parseSyndromeOrdinalList(text);

      // 锁（纯函数支）：0 序号不入库；X005 不匹配 P 码；仅合法行落映射。
      expect(map.containsKey(0), isFalse);
      expect(map.containsKey(1), isFalse);
      expect(map[2], 'P009');
      expect(map.length, 1);
    });
  });

  group('parseOrdinalNumber · 序数提取边界', () {
    test('中文 / 阿拉伯序数正确提取', () {
      // 锁（纯函数支）：「第 N」序数 → 整数。
      expect(parseOrdinalNumber('先练第三个'), 3);
      expect(parseOrdinalNumber('选第二条'), 2);
      expect(parseOrdinalNumber('第十条'), 10);
      expect(parseOrdinalNumber('第八个吧'), 8);
    });

    test('非选择句（无「第 N」）→ null', () {
      // 锁（纯函数支）：普通闲聊不提取序数，调用方走别名 / 兜底分支。
      expect(parseOrdinalNumber('今天这章写得怎么样'), isNull);
      expect(parseOrdinalNumber('先把 P005 练一下'), isNull);
    });
  });
}
