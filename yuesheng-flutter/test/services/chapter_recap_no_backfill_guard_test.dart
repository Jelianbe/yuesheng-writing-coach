// ─────────────────────────────────────────────────────────────
// 「不做 backfill」反向验收（T-20261220-03 立 · T-20261220-04 加硬）
//
// 舰长口径：**只对上线后新发生诊断的章节生成**；「任何循环全书生成的实现一律判红」。
// 这里把它落成静态判据，而不是报告里的一句话。
//
// ★ **本文件绿 ≠ 不存在 backfill 实现**（把这句话写死，别让下一个人当完备性证明）：
//   名字扫描永远可被「改名 / 不带括号的 tear-off（`x.buildRecaps`）」绕过。
//   **唯一的结构性保证是：`ChapterRecapService` 不存在多章循环 API**
//   （判据 1 现在扫的是「零出现」，因为实现已在 T-20261220-04 被删除；
//   若有人重新写一个循环实现，判据 1 会红，review 也会看见）。
//
//   判据 1：`buildRecaps` 在 lib/ 内**零出现**（去注释后）。实现删除后，
//           任何再现都说明有人**重写**了多章循环入口。
//   判据 1b：`chapter_recap_service.dart` 内不得出现 `List<Chapter>` 入参形态
//           （多章形状的 API 签名）。
//   判据 2：`generateForChapter(` 只许出现在两处 —— 定义处（wiring）与
//           诊断 runner 的单章触发；出现第三处就说明有人在批量生成。
//   判据 3：wiring 里不许出现「遍历章节后调用生成」的组合（粗判：
//           `generateForChapter` 的定义只有 1 处，没有收 `List<chapterId>` 的重载）。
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
  const servicePath = 'lib/services/chapter_recap_service.dart';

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

  test('判据 1：多章入口 buildRecaps 在 lib/ 内零出现（实现已删，再现即重写）', () {
    final hits = <String>[
      for (final f in files)
        if (f.code.contains('buildRecaps')) f.path,
    ];
    expect(
      hits,
      isEmpty,
      reason:
          '有人在生产面重建/调用了多章入口（这就是 backfill 的形状）：'
          '\n${hits.join("\n")}',
    );
  });

  test('判据 1b：摘要服务不得出现 List<Chapter> 入参形态（多章 API 签名）', () {
    final code = files.firstWhere((f) => f.path == servicePath).code;
    expect(
      code.contains('List<Chapter>'),
      isFalse,
      reason: '带 List<Chapter> 的签名就是「整本循环」的形状；单章入口只收单章标量参数',
    );
  });

  test('判据 2：单章入口 generateForChapter 只许出现在 wiring 定义处与诊断 runner', () {
    final hits = <String>[
      for (final f in files)
        if (f.code.contains('generateForChapter(')) f.path,
    ];
    expect(hits.toSet(), <String>{
      wiringPath,
      runnerPath,
    }, reason: '出现第三处调用 = 有人在批量生成章节摘要（backfill）');
  });

  test('判据 3：wiring 内 generateForChapter 的**定义**只有 1 处（没有批量重载）', () {
    final code = files.firstWhere((f) => f.path == wiringPath).code;
    final defs = _count(code, 'Future<RecapOutcome> generateForChapter');
    expect(defs, 1, reason: '多一个重载就可能收 List<chapterId>，等于开 backfill 后门');
  });
}
