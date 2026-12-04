// ─────────────────────────────────────────────────────────────
// a003_five_question_parity_test — A003 注入面 ↔ 学员面 五切面一致性
//
// T-20261204-08 判据 J3 / J4（R-027 报批稿 §6.1）：
//   J3：注入面（skills_training_p4）A003 方法句的切面集合
//        ⊇ 学员面（action_learner_notes）A003 howTo 的五切面，双向差集为空。
//   J4：负向 —— 把注入面改回旧五问 ⇒ J3 必红。
//
// 为什么不用「两边都含『为什么』」这种弱判据：切面是一个集合，
// 必须逐个切面比对（谁在／发生了什么／读者现在最不想看到什么发生／
// 为什么／接下来）。旧串「读者在等什么？」是**另一个切面**，
// 字符串相似度高但语义不同 —— 弱判据抓不到它。
//
// 切面**不硬编码**：从学员面 howTo 的 `**切面**` 标记里提取，
// 学员面才是源；注入面是副本。
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/action_learner_notes.dart';

/// 从源码里取 A003 段的「**方法**：…」整行。
///
/// 不能用 `firstWhere` 全局找 `**方法**` —— 该文件里每个动作都有一行。
/// 必须先锚到 `### A003 五问法` 标题，再取其后的第一行方法句。
String _a003MethodLine() {
  final src = File('lib/services/skills_training_p4.dart').readAsStringSync();
  final lines = src.split('\n');
  final head = lines.indexWhere((l) => l.startsWith('### A003 五问法'));
  expect(head, greaterThanOrEqualTo(0), reason: '注入面找不到 A003 标题');
  for (var i = head + 1; i < lines.length; i++) {
    if (lines[i].startsWith('### ')) break; // 越界到下一个动作 ⇒ 没找到
    if (lines[i].startsWith('**方法**')) return lines[i];
  }
  fail('A003 段内找不到「**方法**」行');
}

/// 从学员面 A003 的 howTo 里提取 `**切面**` 标记。
List<String> _learnerFacets() {
  final note = kActionLearnerNotes.firstWhere((n) => n.id == 'A003');
  final out = <String>[];
  final re = RegExp(r'\*\*(.+?)\*\*');
  for (final step in note.howTo) {
    for (final m in re.allMatches(step)) {
      out.add(m.group(1)!);
    }
  }
  return out;
}

void main() {
  test('J3 注入面五切面 ⊇ 学员面五切面，双向差集为空', () {
    final facets = _learnerFacets();
    expect(facets.length, 5, reason: '学员面 A003 应有五个切面，实得 $facets');

    final method = _a003MethodLine();

    final missing = facets.where((f) => !method.contains(f)).toList();
    expect(missing, isEmpty, reason: '注入面缺少学员面切面：$missing\n注入行：$method');
  });

  test('J3-b 注入面不得残留旧切面「读者在等什么」', () {
    final method = _a003MethodLine();
    expect(
      method.contains('读者在等什么'),
      isFalse,
      reason: '旧切面「读者在等什么」是考生视角，与学员面「读者现在最不想看到什么发生」不是同一件事',
    );
  });

  test('J3-c 五个问题总数口径不变（3 必答 + 2 进阶 = 5）', () {
    final method = _a003MethodLine();
    expect(method.contains('五个问题'), isTrue, reason: '首句「提出五个问题」应保留');
    expect(method.contains('三个必答'), isTrue, reason: '新串应显式标出 3 必答');
    expect(method.contains('两个进阶'), isTrue, reason: '新串应显式标出 2 进阶');
  });
}
