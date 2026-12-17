// ─────────────────────────────────────────────────────────────
// diagnostic_reference_page_test — 诊断资料区测试（ADR-C122 一期）
//
// 覆盖：
//   1. 列表页渲染全部 34 条症候（编号+名称+一句解读）
//   2. 详情页四区块展示（这是什么/为什么是问题/常见表现/对应训练动作）
//   3. syndromeLearnerNoteById 命中与未命中
//   4. 点动作 chip → 弹层打开且含该动作「一句话」（T-20261202-04 C2/C3）
//   5. 弹层内五段标题齐全（「一句话」段无标题 ⇒ 只有五个标题）
//   6. 缺正文的动作不渲染 chip（不给死按钮）
//   7. 页脚「后续版本」文案已删除（T-20261202-04 C4）
//
// 纯展示页测试。R-027 面：只读引用 skill_registry 的动作名表（不改注入文本）；
// 2026-12-02 起守护「学员面不露编号」。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/features/growth/action_reference_sheet.dart';
import 'package:writingcoach/features/growth/diagnostic_reference_page.dart';
import 'package:writingcoach/services/action_learner_notes.dart';
import 'package:writingcoach/services/skill_registry.dart' show actionNameOf;
import 'package:writingcoach/services/syndrome_learner_notes.dart';
import 'package:writingcoach/services/syndrome_registry.dart';

void main() {
  // ★ 2026-10-06：条数口径从硬编码 34 改为**从注册表派生**
  // （资料区补齐 P035–P037 后为 37）。教训：硬编码条数在每次新增症候时
  // 都会变成「必须记得改的第二个地方」——ADR-C122 建资料区时写了 34，
  // 注册表新增 3 条后就漂了 3 天没人发现。派生口径让漂移**不可能发生**。
  //
  // 同源：资料区应覆盖注册表全部症候（纯展示，不进注入链）。
  final int expectedCount = kSyndromeRegistry.length;

  test('数据完整性：条数与注册表一致，编号与名称齐全、actionRefs 非空', () {
    expect(kSyndromeLearnerNotes.length, expectedCount);
    // 反向对账：注册表每条都必须在资料区有对应条目（缺一条即红）
    final covered = kSyndromeLearnerNotes.map((n) => n.id).toSet();
    final missing = kSyndromeRegistry
        .map((SyndromeRecord s) => s.id)
        .where((String id) => !covered.contains(id))
        .toList();
    expect(missing, isEmpty, reason: '注册表有但资料区未覆盖：$missing（资料区应覆盖全部症候）');

    for (final note in kSyndromeLearnerNotes) {
      expect(note.id, startsWith('P'));
      expect(note.name, isNotEmpty);
      expect(note.what, isNotEmpty);
      expect(note.why, isNotEmpty);
      expect(note.signs, isNotEmpty);
      expect(note.actionRefs, isNotEmpty);
      // 幽灵键消歧：编号不重复
      expect(
        kSyndromeLearnerNotes.where((n) => n.id == note.id).length,
        1,
        reason: '${note.id} 重复',
      );
    }
  });

  testWidgets('列表页：渲染全条 + 首尾条目可见', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: DiagnosticReferenceListPage()),
      ),
    );
    await tester.pumpAndSettle();

    // 头部标题
    expect(find.text('教学资料'), findsOneWidget);
    // 列表项（ListView 懒加载，断言首条与条数来源数据）
    // T-20261204-05：列表页不露裸编号，与详情页同口径；名称仍须在。
    expect(find.text('P001'), findsNothing, reason: '列表页不得出现症候裸编号');
    expect(find.text('情绪标签化'), findsOneWidget);
    // 底部条目需滚动可见——直接断言数据源长度（UI 渲染由首条抽查代表）
    expect(kSyndromeLearnerNotes.length, expectedCount);
  });

  testWidgets('详情页：四区块字段完整展示', (tester) async {
    final note = kSyndromeLearnerNotes.first; // P001 情绪标签化
    await tester.pumpWidget(
      MaterialApp(home: SyndromeLearnerDetailPage(note: note)),
    );

    // 区块标题
    expect(find.text('这是什么'), findsOneWidget);
    expect(find.text('为什么是问题'), findsOneWidget);
    expect(find.text('常见表现'), findsOneWidget);
    expect(find.text('对应训练动作'), findsOneWidget);

    // 内容字段
    expect(find.text(note.what), findsOneWidget);
    expect(find.text(note.why), findsOneWidget);
    for (final sign in note.signs) {
      expect(find.text(sign), findsOneWidget);
    }
    for (final ref in note.actionRefs) {
      // R-027 裁定 2026-12-02：chip 显示动作名；编号不上学员面。
      expect(find.text(actionNameOf(ref) ?? '训练动作'), findsOneWidget);
      expect(find.text(ref), findsNothing, reason: '学员面不得出现动作编号 $ref');
    }
    // 详情页整行不露症候编号（列表页同口径，见 T-20261204-05）
    expect(find.text(note.id), findsNothing, reason: '详情页不得出现症候编号 ${note.id}');
  });

  test('syndromeLearnerNoteById：命中与未命中', () {
    final hit = syndromeLearnerNoteById('P034');
    expect(hit, isNotNull);
    // R-027：学员笔记判据名由 registry 派生，断言跟随真源，不再手抄判据名。
    expect(hit!.name, syndromeNameFor('P034'));

    expect(syndromeLearnerNoteById('P999'), isNull);
  });

  // ───────────────────────────────────────────────────────────
  // T-20261202-04：训练动作 chip → 正文弹层（落点 = 甲 · chip 弹层）
  //
  // 定位口径：一律用 `Key('action-chip-$ref')`，**不用** find.text(动作名)——
  // 动作名在 chip 与弹层 header 两处都渲染，用文本计数会撞成 2（卡 R2）。
  // ───────────────────────────────────────────────────────────

  /// 详情页 + 放大视口。
  ///
  /// 详情页 body 是 `ListView`（懒构建）：默认 800×600 视口下「对应训练动作」
  /// 不一定 build ⇒ chip 既 tap 不到，缺席断言也会**真空通过**。
  /// 放大 + 阳性对照 + `reset` 是 flutter-widget-test-false-green ① 的堵法。
  Future<void> pumpDetailPage(
    WidgetTester tester,
    SyndromeLearnerNote note,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: SyndromeLearnerDetailPage(note: note)),
    );
    await tester.pumpAndSettle();
  }

  /// 点指定动作 chip 并等弹层动画结束（断言 chip 先存在，否则是夹具没渲染）
  Future<void> openActionSheet(WidgetTester tester, String ref) async {
    final chip = find.byKey(Key('action-chip-$ref'));
    expect(
      chip,
      findsOneWidget,
      reason: 'chip 未渲染：ref=$ref（缺正文的 ref 按设计不渲染 chip）',
    );
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  testWidgets('点动作 chip → 弹层打开，且含该动作「一句话」', (tester) async {
    final note = kSyndromeLearnerNotes.first; // P001 情绪标签化
    final ref = note.actionRefs.first;
    final body = actionLearnerNoteOf(ref);
    expect(body, isNotNull, reason: '前置：$ref 必须有正文，否则 chip 不渲染，本条测不到弹层');

    await pumpDetailPage(tester, note);
    // 阴性前提：没点时弹层不该在树上 —— 让「点了才出现」成为可判的因果
    expect(
      find.text(body!.oneLine),
      findsNothing,
      reason: '未点 chip 前页面就出现了「一句话」⇒ 断言无法证明是点击打开的',
    );

    await openActionSheet(tester, ref);

    expect(
      find.byType(ActionReferenceSheet),
      findsOneWidget,
      reason: '点 chip 后弹层未打开（chip 是死按钮 / onTap 未接线）',
    );
    expect(
      find.text(body.oneLine),
      findsOneWidget,
      reason: '弹层里没有 $ref 的「一句话」⇒ 弹层读错了动作或丢了一段',
    );
  });

  testWidgets('弹层内五段标题齐全（「一句话」段无标题，故只有五个）', (tester) async {
    final note = kSyndromeLearnerNotes.first;
    await pumpDetailPage(tester, note);
    await openActionSheet(tester, note.actionRefs.first);

    // 六段 = 一句话 + 五段带标题段。一句话段是裸渲染，没有标题 ⇒ 只断这五个。
    for (final title in const ['什么时候用', '怎么做', '做到什么程度算过', '别做成这样', '一次多久']) {
      expect(
        find.text(title),
        findsOneWidget,
        reason: '弹层缺段标题「$title」（C3 六段齐全：缺标题 ⇒ 该段没渲染）',
      );
    }
  });

  testWidgets('缺正文的动作不渲染 chip（不给死按钮）', (tester) async {
    // 注册表里有 A017–A026，正文库只有 A001–A016（卡 C6：无正文就不给触点）。
    const bodyless = 'A017';
    expect(
      actionLearnerNoteOf(bodyless),
      isNull,
      reason: '前置：$bodyless 必须无正文；若已补正文，本条须改用另一个无正文动作',
    );

    final base = kSyndromeLearnerNotes.first;
    // 同一条目内做对照：A001 有正文（应渲染），A017 无正文（不该渲染）。
    // 单看「找不到 A017」会在夹具本身没渲染时空过，所以必须配对。
    final probe = SyndromeLearnerNote(
      id: base.id,
      what: base.what,
      why: base.why,
      signs: base.signs,
      actionRefs: const ['A001', bodyless],
    );

    await pumpDetailPage(tester, probe);

    expect(
      find.text('对应训练动作'),
      findsOneWidget,
      reason: '阳性对照：动作区块未渲染，下面的缺席断言无效',
    );
    expect(
      find.byKey(const Key('action-chip-A001')),
      findsOneWidget,
      reason: '阳性对照：有正文的动作必须渲染 chip，否则本条夹具是空的',
    );
    expect(
      find.byKey(const Key('action-chip-$bodyless')),
      findsNothing,
      reason: '$bodyless 没有正文却给了可点 chip ⇒ 学员点开是空弹层（卡 R4 死按钮）',
    );
  });

  testWidgets('详情页已删除「后续版本」页脚文案（C4）', (tester) async {
    final note = kSyndromeLearnerNotes.first;
    await pumpDetailPage(tester, note);

    // ★ 阳性对照：页脚原本与 chip 同在最后一个区块，先证明该区块已 build；
    //   否则 findsNothing 会在「视口外未构建」时真空通过。
    expect(
      find.text('对应训练动作'),
      findsOneWidget,
      reason: '阳性对照：最后一区块未渲染，下面的缺席断言不构成证据',
    );
    expect(
      find.byKey(Key('action-chip-${note.actionRefs.first}')),
      findsOneWidget,
      reason: '阳性对照：chip 未渲染，说明该区块内容未 build',
    );

    expect(
      find.textContaining('后续版本'),
      findsNothing,
      reason: '页脚「训练动作详情见后续版本」应整行删除（C4：落地后它是假话）',
    );
    expect(find.textContaining('二期挂载'), findsNothing, reason: '页脚旧措辞不得回潮（C4）');
  });
}
