// ─────────────────────────────────────────────────────────────
// 退役 app_state key 守卫（2026-12-20 · `T-20261220-01` §十一）
//
// 治的不是「库里还有一行数据」，而是「这个名字被未来功能复用」：
// 复用会让历史值（如 `api_config_hint_seen='true'`）冒充当前状态，
// 把「每次触发」的 nudge 静默压成「一次也不触发」——而且没人会去查历史数据。
//
// ⇒ 判据：`kRetiredAppStateKeys` 里的名字，**除登记表自身外**，不得在 `lib/` 出现。
//    （注释里提到它是允许的：那是解释历史，不是使用它。）
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/app_state_retired_keys.dart';

/// 去注释后只留代码字符（`//` 行注释 + `/* */` 块注释）。
///
/// 已知局限：字符串字面量里的 `//`（如 URL）会吞掉该行剩余部分 —— 方向是**保守的**，
/// 只会漏报不会误报；而真正的复用一定写成独立字面量，不藏在 URL 后面。
String _codeOnly(String src) {
  final buf = StringBuffer();
  var i = 0;
  while (i < src.length) {
    if (src.startsWith('//', i)) {
      while (i < src.length && src[i] != '\n') {
        i++;
      }
    } else if (src.startsWith('/*', i)) {
      final end = src.indexOf('*/', i + 2);
      i = end < 0 ? src.length : end + 2;
    } else {
      buf.write(src[i]);
      i++;
    }
  }
  return buf.toString();
}

void main() {
  test('登记表不为空：退役 key 必须留在表里（防「删表即变绿」）', () {
    expect(
      kRetiredAppStateKeys,
      contains('api_config_hint_seen'),
      reason: '删掉这条登记等于允许复用该名字；要复用得改这条测试并写明理由',
    );
  });

  test('lib/ 内除登记表外不得出现退役 key 字面量', () {
    const registry = 'lib/data/app_state_retired_keys.dart';
    final lib = Directory('lib');
    expect(
      lib.existsSync(),
      isTrue,
      reason: 'flutter test 的 CWD 应为包根（yuesheng-flutter/）；找不到 lib/ 说明调用方式变了',
    );

    final hits = <String>[];
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.replaceAll('\\', '/');
      if (rel == registry) continue;
      final code = _codeOnly(entity.readAsStringSync());
      for (final key in kRetiredAppStateKeys) {
        if (code.contains(key)) hits.add('$rel: $key');
      }
    }

    expect(
      hits,
      isEmpty,
      reason:
          '以下位置复用了退役 key（要把名字用回来，先从登记表移除并说明安全性）：'
          '\n${hits.join("\n")}',
    );
  });
}
