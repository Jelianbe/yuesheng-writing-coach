// cross_piece_review 用例（`T-20261211 队列6`）
//
// 覆盖：提示词构造（空清单/空正文不发）、解析三态（维持/撤回/未判）、
// 未知 id 丢弃、缺失 id 不默认维持、非 JSON 全未判、汇总口径。

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/cross_piece_review.dart';

void main() {
  const items = [
    ReviewItem(
      id: 'P002#1',
      phenomenon: '第一章前两段连续三段履历式交代',
      dimensionName: '信息倾泻',
      severity: 'L2',
      evidence: ['她仍然记得，十八岁那年听闻世'],
    ),
    ReviewItem(
      id: 'P003#2',
      phenomenon: '结尾处视角跳到对方心里',
      dimensionName: '视角漂移',
      severity: 'L1',
      evidence: ['寻常人看他一眼，都会觉得两目'],
    ),
  ];

  group('提示词构造', () {
    test('整章正文 + 问题清单都进用户段，引文带引号', () {
      final user = buildCrossPieceReviewUser(
        chapterTitle: '第一章 匆匆百年',
        chapterText: '　　大胤，东州。',
        items: items,
      );
      expect(user, isNotNull);
      expect(user!, contains('【章】第一章 匆匆百年'));
      expect(user, contains('【正文】'));
      // 正文首尾空白先 trim（缩进不承载语义，省 token）
      expect(user, contains('大胤，东州。'));
      expect(user, contains('id=P002#1'));
      expect(user, contains('引文：「她仍然记得，十八岁那年听闻世」'));
      expect(user, contains('id=P003#2'));
    });

    test('没有可复核项 ⇒ null（不花这一次调用）', () {
      expect(
        buildCrossPieceReviewUser(
          chapterTitle: 'x',
          chapterText: '正文',
          items: const [],
        ),
        isNull,
      );
    });

    test('正文空白 ⇒ null', () {
      expect(
        buildCrossPieceReviewUser(
          chapterTitle: 'x',
          chapterText: '   ',
          items: items,
        ),
        isNull,
      );
    });

    test('系统段把「不新增问题 / 不改引文」写成硬约束', () {
      expect(kCrossPieceReviewSystem, contains('不要新增问题'));
      expect(kCrossPieceReviewSystem, contains('不要改写引文'));
      expect(kCrossPieceReviewSystem, contains('维持|撤回'));
    });
  });

  group('解析', () {
    test('正常 JSON ⇒ 逐条回填，次序按清单', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":[{"id":"P003#2","verdict":"撤回","reason":"章内后文已交代"},'
        '{"id":"P002#1","verdict":"维持","reason":"前两段确实连倒"}]}',
        expectedIds: const ['P002#1', 'P003#2'],
      );
      expect(outcome.kept, 1);
      expect(outcome.withdrawn, 1);
      expect(outcome.unjudged, 0);
      expect(outcome.verdicts.first.id, 'P002#1');
      expect(outcome.verdicts.first.decision, ReviewDecision.kept);
      expect(outcome.withdrawnIds, ['P003#2']);
      expect(outcome.verdicts.last.reason, '章内后文已交代');
    });

    test('```json 围栏与前后缀说明也能抠出 JSON', () {
      final outcome = parseCrossPieceReview(
        '好的，复核如下：\n```json\n{"verdicts":[{"id":"P002#1","verdict":"维持"}]}\n```',
        expectedIds: const ['P002#1', 'P003#2'],
      );
      expect(outcome.kept, 1);
      expect(outcome.unjudged, 1);
    });

    test('模型编出来的未知 id 丢弃', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":[{"id":"P999#9","verdict":"撤回","reason":"编的"}]}',
        expectedIds: const ['P002#1'],
      );
      expect(outcome.withdrawn, 0);
      expect(outcome.unjudged, 1);
    });

    test('清单里没被回话的 id ⇒ unjudged，不默认维持', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":[{"id":"P002#1","verdict":"维持"}]}',
        expectedIds: const ['P002#1', 'P003#2'],
      );
      expect(outcome.kept, 1);
      expect(outcome.unjudged, 1);
      expect(outcome.verdicts.last.decision, ReviewDecision.unjudged);
    });

    test('无法识别的判词 ⇒ unjudged', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":[{"id":"P002#1","verdict":"大概也许"}]}',
        expectedIds: const ['P002#1'],
      );
      expect(outcome.unjudged, 1);
    });

    test('英文判词也认（keep / withdraw）', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":[{"id":"a","verdict":"keep"},{"id":"b","verdict":"Withdraw"}]}',
        expectedIds: const ['a', 'b'],
      );
      expect(outcome.kept, 1);
      expect(outcome.withdrawn, 1);
    });

    test('整段不是 JSON ⇒ 全 unjudged', () {
      final outcome = parseCrossPieceReview(
        '这章我读完了，都还行。',
        expectedIds: const ['P002#1', 'P003#2'],
      );
      expect(outcome.unjudged, 2);
      expect(outcome.kept, 0);
      expect(outcome.withdrawn, 0);
    });

    test('verdicts 不是数组 ⇒ 全 unjudged', () {
      final outcome = parseCrossPieceReview(
        '{"verdicts":"all good"}',
        expectedIds: const ['P002#1'],
      );
      expect(outcome.unjudged, 1);
    });
  });

  test('汇总口径：xreview n / kept / withdrawn / unjudged', () {
    final outcome = parseCrossPieceReview(
      '{"verdicts":[{"id":"a","verdict":"维持"},{"id":"b","verdict":"撤回"}]}',
      expectedIds: const ['a', 'b', 'c'],
    );
    expect(outcome.summary, 'xreview n=3 kept=1 withdrawn=1 unjudged=1');
  });
}
