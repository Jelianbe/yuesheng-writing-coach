// proofreading_detector_test — T-20261206-17 定向测试
//
// 正例 6/6（行级站点，取自四跑包 §3.3）：477 R1 的的 / 511 R2 抽出后。 /
// 627 R2 的笑笑 / 609 R3 ，和 / 543+573 R4 一对 vs 两对。
// 负例 0：27/49/81 网络梗 + 叠词 + 口语 +「背后。」「，或许」+ 引号配对 + 同值/跨作用域。
// AC4：关掉 R1 ⇒ 477 的 R1 不再产出（把 R1 调用注释掉时本文件必红）。
// 585「撒/洒」、607「陷/嵌」、361「别魔/恶魔」属错字/漏字，超出四类规则，已登记待确认。

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/proofreading_detector.dart';

ProofreadingConfig _config() => ProofreadingConfig(
  entityFormRules: [
    EntityFormRule(
      entity: '巴风特',
      aliases: {'巴风特', '黑山羊', '公羊'},
      attribute: '羊角数量',
      valuePattern: RegExp(r'(一对|两对|三对|四对)(?:[^。！？\n]{0,10})?(?:羊角|角)'),
    ),
  ],
);

String _textAt(int line, String content) {
  final lines = List<String>.generate(
    line,
    (i) => i == line - 1 ? content : '',
  );
  return lines.join('\n');
}

String _textAtLines(Map<int, String> contents) {
  final maxLine = contents.keys.reduce((a, b) => a > b ? a : b);
  final lines = List<String>.filled(maxLine, '');
  contents.forEach((line, content) => lines[line - 1] = content);
  return lines.join('\n');
}

void main() {
  group('AC1 正例 6/6（四跑 §3.3 行级站点）', () {
    test('6 个站点全部命中', () {
      final text = _textAtLines({
        477: '　　被摁在树上的芙诺拉的的眼中短暂地挣扎之后，安静了下来。',
        511: '　　克里斯汀的手抽出后。芙诺拉捂着脖子大口喘气。',
        543: '　　可就在这时，巴风特的面部狰狞，头上长出一对仿佛雕刻般精致的羊角。',
        573: '　　巴风特汗毛竖立，两对角的强壮公羊朝着克里斯汀冲来。',
        609: '　　应该是什么魔法造物，这么说自主修复，和身体层面的增幅这裙子也有。',
        627: '　　“没关系啦！”她又转头对巴风特的笑笑。',
      });
      final issues = detectProofreadingIssues(text, config: _config());
      final covered = <String>{};
      for (final issue in issues) {
        covered.add('${issue.rule.code}:${issue.line}');
        if (issue.relatedLine != null) {
          covered.add('${issue.rule.code}:${issue.relatedLine}');
        }
      }
      expect(
        covered,
        containsAll(<String>[
          'R1:477',
          'R2:511',
          'R2:627',
          'R3:609',
          'R4:543',
          'R4:573',
        ]),
      );
    });

    test('R1 477 输出行号 + 原文片段 + 规则号', () {
      final text = _textAt(477, '　　被摁在树上的芙诺拉的的眼中短暂地挣扎之后。');
      final issues = detectProofreadingIssues(text);
      final hit = issues.singleWhere(
        (i) => i.rule == ProofreadingRule.repeatedChar,
      );
      expect(hit.line, 477);
      expect(hit.excerpt, contains('的的'));
      expect(hit.rule.code, 'R1');
    });

    test('R2 511 悬空从句「后。」', () {
      final text = _textAt(511, '　　克里斯汀的手抽出后。芙诺拉捂着脖子大口喘气。');
      final issues = detectProofreadingIssues(text);
      final hit = issues.singleWhere(
        (i) => i.rule == ProofreadingRule.fragment,
      );
      expect(hit.line, 511);
      expect(hit.excerpt, contains('后。'));
    });

    test('R2 627 「的」后接动词重叠', () {
      final text = _textAt(627, '　　“没关系啦！”她又转头对巴风特的笑笑。');
      final issues = detectProofreadingIssues(text);
      final hit = issues.singleWhere(
        (i) => i.rule == ProofreadingRule.fragment,
      );
      expect(hit.line, 627);
      expect(hit.excerpt, contains('笑笑'));
    });

    test('R3 609 逗号紧接并列连词', () {
      final text = _textAt(609, '　　应该是什么魔法造物，这么说自主修复，和身体层面的增幅这裙子也有。');
      final issues = detectProofreadingIssues(text);
      final hit = issues.singleWhere(
        (i) => i.rule == ProofreadingRule.punctuation,
      );
      expect(hit.line, 609);
      expect(hit.excerpt, contains('，和'));
    });

    test('R4 543/573 一对 vs 两对', () {
      final text = _textAtLines({
        543: '　　可就在这时，巴风特的面部狰狞，头上长出一对仿佛雕刻般精致的羊角。',
        573: '　　巴风特汗毛竖立，两对角的强壮公羊朝着克里斯汀冲来。',
      });
      final issues = detectProofreadingIssues(text, config: _config());
      final hit = issues.singleWhere(
        (i) => i.rule == ProofreadingRule.entityForm,
      );
      expect(hit.line, 543);
      expect(hit.relatedLine, 573);
      expect(hit.description, contains('取值不一致'));
    });
  });

  group('AC2 负例 0 误报', () {
    test('网络梗 27/49/81 + 口语「跑不了了」', () {
      final text = _textAtLines({
        27: '　　“丢哪咩！”他从水里抬起头，往那边骂了一句。',
        49: '　　“我的发？！”黑山羊差点背过气去，他认得这个女人。',
        81: '　　我靠！这女人怎么那么兴奋？现在是真的跑不了了，但愿下辈子能投胎成人吧。',
      });
      expect(detectProofreadingIssues(text), isEmpty);
    });

    test('叠词 / 口语 / 故意残句', () {
      final text = _textAtLines({
        1: '　　她慢慢地走着，常常回头，渐渐笑了，人人都说天天向上。',
        2: '　　他走了。就这样。她没说话。',
        3: '　　很久以后。他回来了。',
      });
      expect(detectProofreadingIssues(text), isEmpty);
    });

    test('「背后。」与「，或许」不误报', () {
      final text = _textAtLines({
        187: '　　黑山羊长叹一口气，一个真正的恶魔是不应该有善心的，或许这就是他失败的原因吧。',
        217: '　　右手握拳放在胸口，左手放在背后。',
      });
      expect(detectProofreadingIssues(text), isEmpty);
    });

    test('引号配对不误报', () {
      final text = _textAt(1, '　　“你好。”他说。');
      expect(detectProofreadingIssues(text), isEmpty);
    });

    test('R4 同值 / 跨作用域不误报', () {
      final same = _textAtLines({
        543: '　　巴风特头上长出一对仿佛雕刻般精致的羊角。',
        573: '　　巴风特那一对角的公羊冲了过来。',
      });
      expect(
        detectProofreadingIssues(
          same,
          config: _config(),
        ).where((i) => i.rule == ProofreadingRule.entityForm),
        isEmpty,
      );
      final far = _textAtLines({
        543: '　　巴风特头上长出一对仿佛雕刻般的羊角。',
        900: '　　巴风特露出两对角的公羊形态。',
      });
      expect(
        detectProofreadingIssues(
          far,
          config: _config(),
        ).where((i) => i.rule == ProofreadingRule.entityForm),
        isEmpty,
      );
    });
  });

  group('AC4 关掉规则必须变红', () {
    test('关掉 R1 ⇒ 477 不再报', () {
      final text = _textAt(477, '　　被摁在树上的芙诺拉的的眼中短暂地挣扎之后。');
      final on = detectProofreadingIssues(text);
      expect(on.any((i) => i.rule == ProofreadingRule.repeatedChar), isTrue);
      final off = detectProofreadingIssues(
        text,
        config: const ProofreadingConfig(
          enabledRules: {
            ProofreadingRule.fragment,
            ProofreadingRule.punctuation,
            ProofreadingRule.entityForm,
          },
        ),
      );
      expect(off.any((i) => i.rule == ProofreadingRule.repeatedChar), isFalse);
    });
  });
}
