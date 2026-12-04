// ─────────────────────────────────────────────────────────────
// 分块进度标签纯函数回归（补 2）
//
// `diagnosisProgressLabel` 规则：
//   · current <= 0 || total <= 1 ⇒ null（维持原文案，不出现「0/N」「1/1」）
//   · 否则 ⇒ 「正在{phase} {current}/{total}…」
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/features/writing/diagnosis_progress_label.dart';

void main() {
  group('diagnosisProgressLabel', () {
    test('单块（total=1）⇒ null，维持原文案', () {
      expect(diagnosisProgressLabel('分析分片', 1, 1), isNull);
    });

    test('分块完成（current=0）⇒ null，不出现「0/N」', () {
      expect(diagnosisProgressLabel('分块完成', 0, 3), isNull);
    });

    test('多块中段 ⇒ 「正在{phase} {current}/{total}…」', () {
      expect(diagnosisProgressLabel('分析分片', 2, 3), '正在分析分片 2/3…');
    });

    test('多块首片 ⇒ 1/N 正常出标签', () {
      expect(diagnosisProgressLabel('分析分片', 1, 3), '正在分析分片 1/3…');
    });

    test('current 为负 ⇒ null（越界守卫）', () {
      expect(diagnosisProgressLabel('分析分片', -1, 3), isNull);
    });
  });
}
