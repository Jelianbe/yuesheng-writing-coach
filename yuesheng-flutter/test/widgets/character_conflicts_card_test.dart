// ─────────────────────────────────────────────────────────────
// CharacterConflictsCard — 跨章两处描述不一致核对卡 Widget 测试
//
// 判据真源：T-20261130-01 §4.1 / AC1–AC3。
// 所有「卡内不得出现」的断言都只扫描 CharacterConflictsCard 子树，
// 不把人物详情页卡外的拒绝 / 修正 / 查看原文入口误算进本卡。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/config/app_palette.dart';
import 'package:writingcoach/features/character/character_detail_sections.dart';
import 'package:writingcoach/services/conflict_detector.dart';
import 'package:writingcoach/theme/app_theme.dart';
import 'package:writingcoach/types/character_types.dart';

const _titlePrefix = '两处描述不一致';
const _fixedDescription = '以下为同一人物、同一属性的两处记录。是否冲突、是否有意，由你判断。';
const _evidenceLabel = '记录中的证据文本';
const _missingEvidence = '当前记录中未附证据文本。';
const _missingAnchor = '本条未带可定位原文。';
const _missingChapter = '章标未记录。';
const _deferLabel = '暂不处理';

const _assertionA = CharacterAssertion(
  attribute: '独生子女状态',
  value: '独生子',
  chapter: 3,
  chapterSortOrder: 10,
  timestamp: 1000,
  evidence: '林家家中只养活了一个儿子。',
);

const _assertionB = CharacterAssertion(
  attribute: '独生子女状态',
  value: '出现妹妹',
  chapter: 15,
  chapterSortOrder: 20,
  timestamp: 2000,
  evidence: '后来妹妹进门，喊他哥哥。',
);

const _s1 = ConflictObservation(
  characterName: '林晚晴',
  attribute: '独生子女状态',
  orderedValues: [_assertionA, _assertionB],
  description: '旧摘要：早期「独生子」 → 第15章「出现妹妹」',
);

Finder _inCard(Finder matching) => find.descendant(
  of: find.byType(CharacterConflictsCard),
  matching: matching,
);

Finder _cardText(String text) => _inCard(find.text(text));

Finder _cardTextContaining(String text) => _inCard(find.textContaining(text));

Finder _cardButtons() =>
    _inCard(find.byWidgetPredicate((widget) => widget is ButtonStyleButton));

Widget _host(
  List<ConflictObservation> conflicts, {
  Map<int, int> chapterNoMap = const {10: 3, 20: 15},
  double textScale = 1,
}) {
  return MaterialApp(
    theme: buildAppTheme(),
    builder: textScale == 1
        ? null
        : (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: CharacterConflictsCard(
          conflicts: conflicts,
          chapterNoMap: chapterNoMap,
        ),
      ),
    ),
  );
}

ConflictObservation _observation(
  String attribute,
  CharacterAssertion a,
  CharacterAssertion b,
) => ConflictObservation(
  characterName: '林晚晴',
  attribute: attribute,
  orderedValues: [a, b],
  description: '不得复用的旧摘要',
);

String _snapshot(List<ConflictObservation> conflicts) => jsonEncode([
  for (final observation in conflicts)
    {
      'attribute': observation.attribute,
      'description': observation.description,
      'values': [
        for (final assertion in observation.orderedValues) assertion.toJson(),
      ],
    },
]);

void _expectNoForbiddenCopy() {
  // 阳性对照先证明卡子树已构建；随后所有缺席断言才有意义。
  expect(_cardTextContaining(_titlePrefix), findsAtLeastNWidgets(1));
  for (final forbidden in const [
    '时序矛盾',
    '你写错了',
    '需要修正',
    '设定错误',
    '剧情漏洞',
    '保留 A',
    '保留 B',
    '保留A',
    '保留B',
    '两者都保留',
    '不是冲突',
    '修正',
    '拒绝',
    '查看原文',
    '查看证据',
    '合并设定',
    '以 A 为准',
    '以 B 为准',
  ]) {
    expect(
      _cardTextContaining(forbidden),
      findsNothing,
      reason: '只读核对卡不得出现修改 / 裁决 / 伪定位文案：$forbidden',
    );
  }
}

List<SemanticsData> _cardSemantics(WidgetTester tester) {
  final nodes = <SemanticsNode>[];
  bool visit(SemanticsNode node) {
    nodes.add(node);
    node.visitChildren(visit);
    return true;
  }

  visit(tester.getSemantics(find.byType(CharacterConflictsCard)));
  return nodes.map((node) => node.getSemanticsData()).toList();
}

void main() {
  testWidgets('S1 正常证据：同卡展示 A/B 属性、值、章标与逐字 evidence', (tester) async {
    final before = _snapshot(const [_s1]);
    await tester.pumpWidget(_host(const [_s1]));

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    expect(_cardText(_fixedDescription), findsOneWidget);
    expect(_cardText('来源 A'), findsOneWidget);
    expect(_cardText('来源 B'), findsOneWidget);
    expect(_cardText('属性：独生子女状态'), findsNWidgets(2));
    expect(_cardText('独生子'), findsOneWidget);
    expect(_cardText('出现妹妹'), findsOneWidget);
    expect(_cardText('章标：第3章'), findsOneWidget);
    expect(_cardText('章标：第15章'), findsOneWidget);
    expect(_cardText(_evidenceLabel), findsNWidgets(2));
    expect(_cardText('林家家中只养活了一个儿子。'), findsOneWidget);
    expect(_cardText('后来妹妹进门，喊他哥哥。'), findsOneWidget);

    // 旧结论摘要不得继续出现在新卡；先有上述阳性对照，缺席断言才有效。
    expect(_cardTextContaining('旧摘要'), findsNothing);
    expect(_cardTextContaining('→'), findsNothing);
    expect(_snapshot(const [_s1]), before, reason: '渲染本身不得改动观察数据');
  });

  testWidgets('S2 正常演进：捕快到捕头仍为中立观察且不自动处置', (tester) async {
    const a = CharacterAssertion(
      attribute: '职业',
      value: '捕快',
      chapter: 3,
      chapterSortOrder: 10,
      timestamp: 1000,
      evidence: '他那时还只是一名捕快。',
    );
    const b = CharacterAssertion(
      attribute: '职业',
      value: '捕头',
      chapter: 10,
      chapterSortOrder: 20,
      timestamp: 2000,
      evidence: '升任捕头后，他仍亲自巡夜。',
    );
    final conflicts = [_observation('职业', a, b)];
    final before = _snapshot(conflicts);

    await tester.pumpWidget(_host(conflicts));

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    expect(_cardText(_fixedDescription), findsOneWidget);
    expect(_cardText('捕快'), findsOneWidget);
    expect(_cardText('捕头'), findsOneWidget);
    expect(_cardText('他那时还只是一名捕快。'), findsOneWidget);
    expect(_cardText('升任捕头后，他仍亲自巡夜。'), findsOneWidget);

    final title = tester.widget<Text>(_cardText('两处描述不一致（1）'));
    expect(
      title.style?.color,
      AppPalette.light.textPrimary,
      reason: '正常演进不得使用危险色把观察升级成判决',
    );
    expect(_inCard(find.byIcon(Icons.warning_amber_rounded)), findsNothing);
    expect(_inCard(find.byIcon(Icons.error_outline)), findsNothing);
    expect(_inCard(find.byIcon(Icons.report_problem_outlined)), findsNothing);
    _expectNoForbiddenCopy();
    expect(
      _snapshot(conflicts),
      before,
      reason: 'build 不得自动 reject/correct/resolve',
    );
  });

  testWidgets('S3 缺证缺锚点：空白 evidence 与无身份均诚实降级', (tester) async {
    final semantics = tester.ensureSemantics();
    const a = CharacterAssertion(
      attribute: '独生子女状态',
      value: '独生子',
      chapter: 3,
      timestamp: 1000,
      evidence: '   ',
    );
    const b = CharacterAssertion(
      attribute: '独生子女状态',
      value: '出现妹妹',
      chapter: 15,
      timestamp: 2000,
    );
    final conflicts = [_observation('独生子女状态', a, b)];

    await tester.pumpWidget(_host(conflicts));

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    expect(_cardText(_missingEvidence), findsNWidgets(2));
    expect(_cardText(_missingAnchor), findsNWidgets(2));
    expect(_cardText(_missingChapter), findsNWidgets(2));

    final readableMissingEvidence = tester
        .getSemantics(_cardText(_missingEvidence).first)
        .getSemanticsData();
    expect(readableMissingEvidence.label, contains(_missingEvidence));

    // 有阳性缺证文案后，旧列 / 早期 / 伪造定位都不得出现。
    for (final forbidden in const [
      '早期',
      '章标：第3章',
      '章标：第15章',
      '第3章',
      '第15章',
      '原文写道',
      '第1段',
      '已定位',
    ]) {
      expect(
        _cardTextContaining(forbidden),
        findsNothing,
        reason: '缺锚点时不得回退旧列或伪造原文定位：$forbidden',
      );
    }
    _expectNoForbiddenCopy();
    semantics.dispose();
  });

  testWidgets('混合缺证：A 有证据无锚点，B 无证据有章标', (tester) async {
    const a = CharacterAssertion(
      attribute: '独生子女状态',
      value: '独生子',
      chapter: 3,
      timestamp: 1000,
      evidence: '只记录了“独生子”这三个字。',
    );
    const b = CharacterAssertion(
      attribute: '独生子女状态',
      value: '出现妹妹',
      chapter: 15,
      chapterSortOrder: 20,
      timestamp: 2000,
    );
    await tester.pumpWidget(_host([_observation('独生子女状态', a, b)]));

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    expect(_cardText('只记录了“独生子”这三个字。'), findsOneWidget);
    expect(_cardText(_missingAnchor), findsOneWidget);
    expect(_cardText(_missingChapter), findsOneWidget);
    expect(_cardText(_missingEvidence), findsOneWidget);
    expect(_cardText('章标：第15章'), findsOneWidget);

    // 阳性对照已证明两种降级都被渲染，B 不得借用 A 的证据。
    expect(_cardText(_evidenceLabel), findsOneWidget);
    expect(_cardText('只记录了“独生子”这三个字。'), findsOneWidget);
    expect(_cardText('章标：第3章'), findsNothing);
  });

  testWidgets('空态：冲突列表为空时整卡隐藏且不制造虚假安全感', (tester) async {
    await tester.pumpWidget(_host(const []));

    expect(find.byType(CharacterConflictsCard), findsOneWidget);
    expect(_inCard(find.byType(Card)), findsNothing);
    expect(_cardTextContaining(_titlePrefix), findsNothing);
    expect(_cardText(_fixedDescription), findsNothing);
    expect(_cardText(_deferLabel), findsNothing);
    expect(_cardButtons(), findsNothing);
    for (final falseSafety in const ['暂无冲突', '没有问题', '没有伏笔', '设定一致', '全部正确']) {
      expect(
        _cardTextContaining(falseSafety),
        findsNothing,
        reason: '空态不得把“未检测到”表达成“没有问题”：$falseSafety',
      );
    }
  });

  testWidgets('多条：两项完整渲染、计数为 2、来源各两组且只有一个收尾动作', (tester) async {
    const careerA = CharacterAssertion(
      attribute: '职业',
      value: '捕快',
      chapter: 3,
      chapterSortOrder: 10,
      timestamp: 1000,
      evidence: '他那时还只是一名捕快。',
    );
    const careerB = CharacterAssertion(
      attribute: '职业',
      value: '捕头',
      chapter: 10,
      chapterSortOrder: 20,
      timestamp: 2000,
      evidence: '升任捕头后，他仍亲自巡夜。',
    );
    final conflicts = [_s1, _observation('职业', careerA, careerB)];

    await tester.pumpWidget(_host(conflicts));

    expect(_cardText('两处描述不一致（2）'), findsOneWidget);
    expect(_cardText('来源 A'), findsNWidgets(2));
    expect(_cardText('来源 B'), findsNWidgets(2));
    expect(_cardText('独生子'), findsOneWidget);
    expect(_cardText('出现妹妹'), findsOneWidget);
    expect(_cardText('捕快'), findsOneWidget);
    expect(_cardText('捕头'), findsOneWidget);
    expect(_cardText('林家家中只养活了一个儿子。'), findsOneWidget);
    expect(_cardText('后来妹妹进门，喊他哥哥。'), findsOneWidget);
    expect(_cardText('他那时还只是一名捕快。'), findsOneWidget);
    expect(_cardText('升任捕头后，他仍亲自巡夜。'), findsOneWidget);
    expect(_cardText(_deferLabel), findsOneWidget);
    expect(_cardButtons(), findsOneWidget);
  });

  testWidgets('动作白名单与语义：唯一可点是暂不处理，标题和来源为 header', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(_host(const [_s1]));

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    _expectNoForbiddenCopy();
    expect(_cardButtons(), findsOneWidget);
    expect(
      find.descendant(of: _cardButtons(), matching: find.text(_deferLabel)),
      findsOneWidget,
    );

    for (final header in const ['两处描述不一致（1）', '来源 A', '来源 B']) {
      final data = tester.getSemantics(_cardText(header)).getSemanticsData();
      expect(
        data.flagsCollection.isHeader,
        isTrue,
        reason: '$header 必须向读屏用户表达为标题 / 分组标题',
      );
      expect(data.hasAction(ui.SemanticsAction.tap), isFalse);
    }

    final semanticsData = _cardSemantics(tester);
    final tappable = semanticsData
        .where((data) => data.hasAction(ui.SemanticsAction.tap))
        .toList();
    expect(tappable, hasLength(1), reason: '来源、证据、属性均不得可点击');
    expect(tappable.single.label, contains(_deferLabel));
    expect(tappable.single.flagsCollection.isButton, isTrue);
    expect(tappable.single.hint, contains('不会修改'));
    expect(
      semanticsData.any((data) => data.hasAction(ui.SemanticsAction.longPress)),
      isFalse,
      reason: '不得用长拍提供隐藏裁决动作',
    );
    semantics.dispose();
  });

  testWidgets('点击暂不处理只显示 SnackBar，数据与卡片状态保持不变', (tester) async {
    final conflicts = [_s1];
    final before = _snapshot(conflicts);
    await tester.pumpWidget(_host(conflicts));

    expect(_cardText(_deferLabel), findsOneWidget);
    await tester.tap(_cardText(_deferLabel));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('未修改任何记录'),
      ),
      findsOneWidget,
    );
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);

    expect(_cardText('两处描述不一致（1）'), findsOneWidget);
    expect(_cardText('来源 A'), findsOneWidget);
    expect(_cardText('来源 B'), findsOneWidget);
    expect(_cardText(_assertionA.evidence!), findsOneWidget);
    expect(_cardText(_assertionB.evidence!), findsOneWidget);
    for (final changedState in const ['已处理', '已忽略', '不再提醒']) {
      expect(
        _cardTextContaining(changedState),
        findsNothing,
        reason: '暂不处理不得产生持久状态暗示：$changedState',
      );
    }
    expect(_snapshot(conflicts), before, reason: '点击不得写库或改动传入数据');
  });

  testWidgets('触控：暂不处理实际按钮命中区域不小于 48×48dp', (tester) async {
    await tester.pumpWidget(_host(const [_s1]));

    final button = _cardButtons();
    expect(button, findsOneWidget);
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('动态字体：360×800、200% 字号下不横向溢出且按钮仍可操作', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const longValue = '这是一个没有空格且需要自然换行的超长人物属性值用于验证动态字体下不会被裁剪或被迫横向滚动';
    const longEvidence =
        '第一行记录证据保持逐字可见。\n第二行继续补充人物在早期与后来两次场景中的原始记录，不得截断、省略或伪造定位。';
    const a = CharacterAssertion(
      attribute: '人物属性',
      value: longValue,
      chapter: 3,
      chapterSortOrder: 10,
      timestamp: 1000,
      evidence: longEvidence,
    );
    const b = CharacterAssertion(
      attribute: '人物属性',
      value: '后来状态',
      chapter: 15,
      chapterSortOrder: 20,
      timestamp: 2000,
      evidence: '第二处记录证据。',
    );
    await tester.pumpWidget(_host([_observation('人物属性', a, b)], textScale: 2));

    expect(tester.takeException(), isNull);
    expect(_cardText(longValue), findsOneWidget);
    expect(_cardText(longEvidence), findsOneWidget);
    expect(
      tester.getTopLeft(_cardText('来源 A')).dy,
      lessThan(tester.getTopLeft(_cardText('来源 B')).dy),
      reason: '竖屏下 A/B 必须上下堆叠，不能因大字被迫并列',
    );
    expect(
      _inCard(find.byType(Scrollable)),
      findsNothing,
      reason: '卡内不得嵌套纵向滚动，滚动由外层负责',
    );

    final button = _cardButtons();
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('未修改任何记录'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
