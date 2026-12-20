// ─────────────────────────────────────────────────────────────
// 「不做 backfill」反向验收（2026-12-20 · T-20261220-03）
//
// 舰长口径：**只对上线后新发生诊断的章节生成**；「任何循环全书生成的实现一律判红」。
// 这里把它落成静态判据，而不是报告里的一句话：
//
//   判据 1：`buildRecaps(`（多章入口，List<Chapter>）在 lib/ 内**零调用**。
//           它留着是为了不破坏既有服务形态，但生产面只许走单章入口。
//   判据 2：`generateForChapter(` 只许出现在两处 —— 定义处（wiring）与
//           诊断 runner 的单章触发；出现第三处就说明有人在批量生成。
//   判据 3：wiring 里不许出现「遍历章节后调用生成」的组合（粗判：
//           `generateForChapter(` 与 `listChapters(` 不得同现于同一函数体的循环里，
//           用「wiring 内 generateForChapter 定义只有 1 处」近似拦）。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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

int _count(String haystack, String needle) {
  var n = 0;
  var i = haystack.indexOf(needle);
  while (i >= 0) {
    n++;
    i = haystack.indexOf(needle, i + needle.length);
  }
  return n;
}

void main() {
  const wiringPath = 'lib/services/chapter_recap_wiring.dart';
  const runnerPath =
      'lib/features/writing/writing_coach_panel_diagnosis_runner.dart';

  late List<({String path, String code})> files;

  setUpAll(() {
    final lib = Directory('lib');
    expect(lib.existsSync(), isTrue, reason: 'CWD 应为包根（yuesheng-flutter/）');
    files = [
      for (final e in lib.listSync(recursive: true))
        if (e is File && e.path.endsWith('.dart'))
          (
            path: e.path.replaceAll('\\', '/'),
            code: _codeOnly(e.readAsStringSync()),
          ),
    ];
  });

  test('多章入口 buildRecaps 在 lib/ 内零调用（防批量回填）', () {
    final hits = <String>[
      for (final f in files)
        if (f.code.contains('.buildRecaps(')) f.path,
    ];
    expect(
      hits,
      isEmpty,
      reason:
          '有人在生产面调用了多章入口（这就是 backfill 的形状）：'
          '\n${hits.join("\n")}',
    );
  });

  test('单章入口 generateForChapter 只许出现在 wiring 定义处与诊断 runner', () {
    final hits = <String>[
      for (final f in files)
        if (f.code.contains('generateForChapter(')) f.path,
    ];
    expect(hits.toSet(), <String>{
      wiringPath,
      runnerPath,
    }, reason: '出现第三处调用 = 有人在批量生成章节摘要（backfill）');
  });

  test('wiring 内 generateForChapter 的**定义**只有 1 处（没有批量重载）', () {
    final code = files.firstWhere((f) => f.path == wiringPath).code;
    final defs = _count(code, 'Future<RecapOutcome> generateForChapter');
    expect(defs, 1, reason: '多一个重载就可能收 List<chapterId>，等于开 backfill 后门');
  });
}
