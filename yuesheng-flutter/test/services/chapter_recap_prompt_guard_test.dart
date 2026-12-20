// ─────────────────────────────────────────────────────────────
// 摘要两条禁令守卫（2026-12-20 · T-20261220-03）
//
// 舰长红线：「摘要只做展示与落库，绝不进诊断 prompt」。本文件把它变成门禁：
//
//   判据 1：两条禁令常量必须**在场**（`kRecapNotEvidence` /
//           `kRecapNeverPromptInjected`）—— 删常量等于删口径，要改就改这条测试。
//   判据 2：诊断 prompt 链（注入器 / 注入装配 / prompt 装配 / 分块诊断 /
//           指纹）的源码里**不得出现** `chapter_recap` / `ChapterRecap` /
//           `kRecapNotEvidence` / `kRecapNeverPromptInjected` 任一标识
//           ⇒ 「有人把摘要塞进 prompt」在提交前就红。
//
// 负控（已实测，见本批简报）：往 `message_injector_diagnosis.dart` 加一行
//   `import 'chapter_recap_wiring.dart';` ⇒ 本条测试红。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chapter_recap_service.dart';

/// 诊断 prompt 链的文件名模式（basename）。
final List<RegExp> _promptChain = <RegExp>[
  RegExp(r'^message_injector.*\.dart$'),
  RegExp(r'^diagnosis_injection_.*\.dart$'),
  RegExp(r'^injection_segments\.dart$'),
  RegExp(r'^prompt_assembly_service\.dart$'),
  RegExp(r'^progressive_diagnosis.*\.dart$'),
  RegExp(r'^diagnosis_fingerprint\.dart$'),
];

/// 出现即判红的标识（摘要链的名字）。
const List<String> _forbidden = <String>[
  'chapter_recap',
  'ChapterRecap',
  kRecapNotEvidence,
  kRecapNeverPromptInjected,
];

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
  test('两条禁令常量必须在场（防「删常量即变绿」）', () {
    expect(kRecapNotEvidence, 'recap_is_not_evidence');
    expect(kRecapNeverPromptInjected, 'recap_never_prompt_injected');
  });

  test('诊断 prompt 链不得引用摘要链（摘要不进诊断 prompt）', () {
    final lib = Directory('lib');
    expect(lib.existsSync(), isTrue, reason: 'CWD 应为包根（yuesheng-flutter/）');

    final hits = <String>[];
    var scanned = 0;
    for (final entity in lib.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final name = entity.uri.pathSegments.last;
      if (!_promptChain.any((re) => re.hasMatch(name))) continue;
      scanned++;
      final rel = entity.path.replaceAll('\\', '/');
      final code = _codeOnly(entity.readAsStringSync());
      for (final token in _forbidden) {
        if (code.contains(token)) hits.add('$rel: $token');
      }
    }

    expect(
      scanned,
      greaterThanOrEqualTo(5),
      reason: '扫描面必须覆盖到 prompt 链（数太少说明路径/模式写错了，判据会静默变绿）',
    );
    expect(
      hits,
      isEmpty,
      reason:
          '摘要链被 prompt 链引用（越线：摘要不得进诊断 prompt）：'
          '\n${hits.join("\n")}',
    );
  });
}
