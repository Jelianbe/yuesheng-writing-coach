// ─────────────────────────────────────────────────────────────
// action_reference_sheet_test — 训练动作正文（T-20261202-04）
//
// 覆盖：
//   1. C5 数据完整性：39 条症候的每个 `actionRefs` 都能在 kActionLearnerNotes
//      查到正文，且「专门治」非空 —— 「将来补了 A017–A026 的 chip 却没补正文」
//      ⇒ 学员点开是死按钮，本条必红。
//   2. 派生一致性：`primary + secondary == 注册表反查数`（16 条动作逐条）——
//      「A009 漏一条」那类错的机器守卫。
//   3. 每条正文六段字段非空（C3 数据侧）。
//   4. 缺正文时弹层给兜底文案，不崩。
//
// 设计口径：
//   ★ 断言对象是**数据之间的关系**，不是字面清单：两侧各自取独立真源
//     （症候侧 kSyndromeLearnerNotes / 注册表 kSyndromeRegistry），
//     期望值**不取自被测函数**，避免「期望值 = 被测物」的永真
//     （flutter-widget-test-false-green ⑦）。
//   ★ 不写死「16 条 / 90 个 chip」这类派生总数：动作集合由症候侧并集派生，
//     补了 A017 正文与 chip 时本文件自动跟着扩（version-bump-test-sweep 铁律 5）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/features/growth/action_reference_sheet.dart';
import 'package:writingcoach/services/action_learner_notes.dart';
import 'package:writingcoach/services/syndrome_learner_notes.dart';
import 'package:writingcoach/services/syndrome_registry.dart';

void main() {
  /// 学员面会出现 chip 的动作集合 = 39 条症候 `actionRefs` 的并集。
  /// 这是「哪些动作该有正文」的真源，不是手抄清单。
  final Set<String> chippedActionIds = {
    for (final note in kSyndromeLearnerNotes) ...note.actionRefs,
  };

  test('C5 数据完整性：症候 chip 上的每个动作都能查到正文，且「专门治」非空', () {
    expect(
      chippedActionIds,
      isNotEmpty,
      reason: '前置：症候侧 actionRefs 并集为空 ⇒ 本条空转',
    );

    // 逐 (症候 → 动作) 收集，失败信息能直接指认是哪条症候指向了无正文的动作
    final missing = <String>[];
    for (final note in kSyndromeLearnerNotes) {
      for (final ref in note.actionRefs) {
        if (actionLearnerNoteOf(ref) == null) missing.add('${note.id} → $ref');
      }
    }
    expect(
      missing,
      isEmpty,
      reason:
          '这些动作出现在症候 chip 上，但 kActionLearnerNotes 里没有正文 '
          '⇒ 学员点开是死按钮（卡 C5 / R4）：$missing',
    );

    final noPrimary = [
      for (final id in chippedActionIds)
        if (primarySyndromeIdsOf(id).isEmpty) id,
    ];
    expect(
      noPrimary,
      isEmpty,
      reason: '这些动作的「专门治」为空 ⇒ 弹层「什么时候用」段会漏掉首行：$noPrimary',
    );
  });

  test('派生一致性：专门治 + 也能用在 == 注册表反查数（逐条动作）', () {
    expect(chippedActionIds, isNotEmpty, reason: '前置：动作集合为空 ⇒ 本条空转');

    for (final id in chippedActionIds) {
      final primary = primarySyndromeIdsOf(id);
      final secondary = secondarySyndromeIdsOf(id);
      final registryIds = {
        for (final r in kSyndromeRegistry)
          if (r.actions.contains(id)) r.id,
      };

      expect(
        primary.length + secondary.length,
        registryIds.length,
        reason:
            '$id：专门治 ${primary.length} + 也能用在 ${secondary.length} '
            '≠ 注册表反查 ${registryIds.length} ⇒ 服务症候数与真源脱钩'
            '（派生被改坏，或「专门治」写了注册表未关联的症候）',
      );

      // 上一条只说「对不上」，这一条指出「对不上是因为哪个 ID」：
      // primary 必须 ⊆ 注册表反查集，否则 sum 必然偏大。
      final notInRegistry = primary
          .where((pid) => !registryIds.contains(pid))
          .toList();
      expect(
        notInRegistry,
        isEmpty,
        reason:
            '$id 的 primarySyndromeIds 含注册表 actions 未关联的症候：'
            '$notInRegistry（要么注册表漏给这条症候挂 $id，要么正文写串了动作）',
      );

      // 派生不重不漏：并集大小 == 注册表反查数
      expect(
        {...primary, ...secondary}.length,
        registryIds.length,
        reason: '$id：专门治 ∪ 也能用在 去重后不等于注册表反查数 ⇒ 派生有重复或漏项',
      );
    }
  });

  test('每条正文六段字段都非空（C3 数据侧）', () {
    expect(kActionLearnerNotes, isNotEmpty, reason: '前置：正文库为空');

    final empty = <String>[];
    for (final note in kActionLearnerNotes) {
      if (note.oneLine.trim().isEmpty ||
          note.howTo.isEmpty ||
          note.howTo.any((s) => s.trim().isEmpty) ||
          note.passCriteria.trim().isEmpty ||
          note.antiPattern.trim().isEmpty ||
          note.duration.trim().isEmpty) {
        empty.add(note.id);
      }
    }
    expect(
      empty,
      isEmpty,
      reason:
          '这些动作的正文缺段（一句话 / 怎么做 / 算过 / 别做成这样 / 一次多久）'
          '⇒ 弹层会缺块或空白：$empty',
    );
  });

  testWidgets('缺正文时弹层给兜底文案，不崩', (tester) async {
    // 注册表有 A017–A026，正文库只有 A001–A016（卡 C6：不补正文就不给触点；
    // 本条的「兜底态」是防御路径，chip 侧按设计不渲染）
    const bodyless = 'A017';
    expect(
      actionLearnerNoteOf(bodyless),
      isNull,
      reason: '前置：$bodyless 必须无正文；若已补正文，本条须改用另一个无正文动作',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ActionReferenceSheet(actionId: bodyless)),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('这条动作的说明还没写好。'),
      findsOneWidget,
      reason: '缺正文时没有兜底文案 ⇒ 弹层是一片空白（$bodyless）',
    );
    // 阴性对照：兜底态不该同时渲染正文段（否则兜底分支根本没走到）
    expect(find.text('一次多久'), findsNothing, reason: '缺正文却渲染了正文段 ⇒ 走了错误分支');
  });
}
