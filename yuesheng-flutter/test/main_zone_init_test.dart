// ─────────────────────────────────────────────────────────────
// T-20261209-01 条目1：入口 zone 一致性守卫
//
// 背景：`WidgetsFlutterBinding.ensureInitialized()` 必须在与 `runApp` 相同的
// zone 内调用，否则 Flutter debugCheckZone 在冷启动报「Zone mismatch」，
// error_logs 每次冷启动 +1 条（category='render'）。模拟器取证见卡面 §六·补3。
//
// 本测试为源码结构守卫（能变红）：
//   - 旧代码（ensureInitialized 在 runZonedGuarded 外）⇒ 断言 2 红
//   - ensureInitialized 挪到 runApp 之后 ⇒ 断言 3 红
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('main(): ensureInitialized 位于 runZonedGuarded 闭包内且先于 runApp', () {
    final src = File(
      'lib/main.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    final mainStart = src.indexOf('void main()');
    expect(
      mainStart,
      greaterThanOrEqualTo(0),
      reason: 'main.dart 找不到 void main()',
    );
    final body = src.substring(mainStart);
    final zoneIdx = body.indexOf('runZonedGuarded(');
    final initIdx = body.indexOf('WidgetsFlutterBinding.ensureInitialized()');
    final runAppIdx = body.indexOf('runApp(');
    expect(zoneIdx, greaterThanOrEqualTo(0), reason: '缺少 runZonedGuarded(');
    expect(
      initIdx,
      greaterThan(zoneIdx),
      reason:
          'ensureInitialized 必须在 runZonedGuarded 内（与 runApp 同 zone，防 Zone mismatch）',
    );
    expect(
      initIdx,
      lessThan(runAppIdx),
      reason: 'ensureInitialized 必须先于 runApp',
    );
  });
}
