// ─────────────────────────────────────────────────────────────
// severity_single_source_test — severity 白名单单真源守卫（T-20261220-04 B3）
//
// 归一前四份手抄：
//   1. diagnosis_parser._kValidSeverities
//   2. output_whitelist._severityAllowed
//   3. diagnosis_validator 内联 ['L1','L2','L3'].contains(...)
//   4. tables_diagnosis 的 drift CHECK 内联 const ['L1','L2','L3']
// 任一处漏改 ⇒ 解析 / 校验 / 落库三面对同一取值给出三种判决。
//
// 判据（三条都必须绿）：
//   A. kValidSeverities 与 kSeverityLabels 键集**双向相等**（值域 ↔ 标签不会漂）
//   B. lib/ 内除真源外**零** `'L1', 'L2', 'L3'` 字面量（drift 生成物豁免，见下）
//   C. 四份历史落点均引用 kValidSeverities（静态断言，防回潮）
//
// 豁免说明：`lib/data/database/database.g.dart` 是 build_runner 生成物，
// 其中的 `const ['L1','L2','L3']` 是 drift 把 .check() 表达式**常量折叠**后的
// 镜像 —— 源改完后生成物逐字节不变（同一组字面量），故不要求重生成，
// 也不计入判据 B（否则每次 build_runner 都会把这条打红）。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/teaching_labels.dart';

const _kLiteral = "'L1', 'L2', 'L3'";

/// 被豁免的生成物 / 本守卫自身。
const _kExemptSuffixes = <String>[
  'lib/config/teaching_labels.dart', // 真源本身
  'lib/data/database/database.g.dart', // drift 生成镜像（常量折叠）
];

void main() {
  test('A 值域与标签键集双向相等', () {
    expect(kValidSeverities.toSet(), kSeverityLabels.keys.toSet());
    expect(kValidSeverities, hasLength(kSeverityLabels.length));
    // 顺序也锁：解析白名单的顺序是「升序档位」的隐含契约。
    expect(kValidSeverities, ['L1', 'L2', 'L3']);
  });

  test('B lib/ 内除真源与生成物外零内联字面量', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final rel = entity.path.replaceAll('\\', '/');
      if (_kExemptSuffixes.any(rel.endsWith)) continue;
      if (entity.readAsStringSync().contains(_kLiteral)) offenders.add(rel);
    }
    expect(
      offenders,
      isEmpty,
      reason:
          '以下文件仍在手抄 severity 字面量，请改用 config/teaching_labels.dart '
          '的 kValidSeverities：$offenders',
    );
  });

  test('C 四份历史落点均引用单真源', () {
    const sites = <String>[
      'lib/services/diagnosis_parser.dart',
      'lib/services/output_whitelist.dart',
      'lib/services/diagnosis_validator.dart',
      'lib/data/database/tables_diagnosis.dart',
    ];
    for (final path in sites) {
      final src = File(path).readAsStringSync();
      expect(
        src.contains('kValidSeverities'),
        isTrue,
        reason: '$path 未引用 kValidSeverities（B3 收口回潮）',
      );
    }
  });
}
