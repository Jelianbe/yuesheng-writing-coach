// ─────────────────────────────────────────────────────────────
// failure_round_scope_test — AC1 重试收口 / AC4 重启水合纯函数判据
//
// 覆盖：
//   1. locateRoundUserIndex：锚点为 user 行 / 半截 assistant 行 / 失败卡行，
//      均回指本轮 user 行；锚点前无 user 行 ⇒ null。
//   2. failureRoundBodyIds：圈定本轮失败卡 + 半截行，不跨到下一轮；
//      成功轮的卡 / 行不在范围。
//   3. hydrateFailedUserIds：严格相邻判据——紧邻前一条是 user 行才标；
//      db8 孤儿卡形态（userA → assistant 成功 →（旧 user 已删）→ 孤儿卡）
//      不得把 userA 误标失败；开头 / 前置非 user 行 ⇒ 不标。
//   4. ChatStore.setMessages 水合：truncated 标记 + 失败 user 行同口径重建。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/features/chat/failure_round_scope.dart';
import 'package:writingcoach/providers/chat_store.dart';

Message _msg(
  String id,
  String role,
  String content, {
  String type = 'chat',
  int truncated = 0,
  int timestamp = 1700000000,
}) => Message(
  id: id,
  sessionId: 's1',
  role: role,
  content: content,
  timestamp: timestamp,
  messageType: type,
  truncated: truncated,
);

void main() {
  group('locateRoundUserIndex', () {
    test('锚点即 user 行 ⇒ 命中自身', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('a1', 'assistant', '半截', truncated: 1),
      ];
      expect(locateRoundUserIndex(msgs, 'u1'), 0);
    });

    test('锚点为半截 assistant 行 ⇒ 回指前一条 user 行', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('a1', 'assistant', '半截', truncated: 1),
      ];
      expect(locateRoundUserIndex(msgs, 'a1'), 0);
    });

    test('锚点为失败卡行 ⇒ 回指其前的 user 行', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
      ];
      expect(locateRoundUserIndex(msgs, 'f1'), 0);
    });

    test('锚点前无 user 行 ⇒ null（不臆造本轮）', () {
      final msgs = [_msg('a1', 'assistant', '半截', truncated: 1)];
      expect(locateRoundUserIndex(msgs, 'a1'), isNull);
    });
  });

  group('failureRoundBodyIds（AC1 收口范围）', () {
    test('圈定本轮失败卡 + 半截行，user 行本身不在范围', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('a1', 'assistant', '半截', truncated: 1),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
      ];
      expect(failureRoundBodyIds(msgs, 'u1'), ['a1', 'f1']);
    });

    test('半截行锚点同样圈出同轮失败卡', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('a1', 'assistant', '半截', truncated: 1),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
      ];
      expect(failureRoundBodyIds(msgs, 'a1'), ['a1', 'f1']);
    });

    test('下一条 user 行之后的成功行 / 卡不纳入（不误删其它轮）', () {
      final msgs = [
        _msg('u1', 'user', '失败轮'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
        _msg('u2', 'user', '重发轮'),
        _msg('a2', 'assistant', '成功回复'),
        _msg('r2', 'system', '{}', type: 'diagnosis_result'),
      ];
      expect(failureRoundBodyIds(msgs, 'f1'), ['f1']);
    });

    test('无失败卡 / 半截行 ⇒ 空列表', () {
      final msgs = [_msg('u1', 'user', '聊一句')];
      expect(failureRoundBodyIds(msgs, 'u1'), isEmpty);
    });
  });

  group('hydrateFailedUserIds（AC4 严格相邻判据）', () {
    test('失败卡紧邻前一条是 user 行 ⇒ 标该 user 行失败', () {
      final msgs = [
        _msg('u1', 'user', '诊断一下'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
      ];
      expect(hydrateFailedUserIds(msgs), {'u1'});
    });

    test('db8 孤儿卡：userA → assistant 成功 →（旧 user 已删）→ 孤儿卡，不误标 userA', () {
      final msgs = [
        _msg('u1', 'user', '帮我看一下这一章的开头'),
        _msg('a1', 'assistant', '成功回复'),
        _msg(
          'f1',
          'assistant',
          '{"failureCount":1,"reason":"llm_call_failed"}',
          type: 'diagnosis_failed',
        ),
      ];
      final failed = hydrateFailedUserIds(msgs);
      expect(failed, isEmpty, reason: '孤儿卡前一条是 assistant 成功行，不得误标 userA');
    });

    test('失败卡在列表开头 ⇒ 孤儿，不标任何行', () {
      final msgs = [
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
        _msg('u1', 'user', '后续消息'),
      ];
      expect(hydrateFailedUserIds(msgs), isEmpty);
    });

    test('多轮失败：只有紧邻 user 行的卡才被反推', () {
      final msgs = [
        _msg('u1', 'user', '第一轮'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
        _msg('u2', 'user', '第二轮'),
        _msg('a2', 'assistant', '成功'),
        _msg('f2', 'assistant', '{}', type: 'diagnosis_failed'),
      ];
      expect(hydrateFailedUserIds(msgs), {'u1'});
    });
  });

  group('ChatStore.setMessages 水合', () {
    test('重启后 truncated 标记与失败 user 行同口径重建', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(chatStoreProvider.notifier);

      notifier.setMessages([
        _msg('u1', 'user', '诊断一下'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
        _msg('a1', 'assistant', '半截', truncated: 1),
      ]);

      final state = container.read(chatStoreProvider);
      expect(state.isFailed('u1'), isTrue, reason: '紧邻失败卡的 user 行被水合为失败');
      expect(
        state.isTruncated('a1'),
        isTrue,
        reason: 'truncated 行回到 truncatedMessageIds',
      );
    });

    test('孤儿卡形态水合后无失败标记（宁可少标，不可错标）', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(chatStoreProvider.notifier);

      notifier.setMessages([
        _msg('u1', 'user', '上一轮成功消息'),
        _msg('a1', 'assistant', '成功回复'),
        _msg('f1', 'assistant', '{}', type: 'diagnosis_failed'),
      ]);

      final state = container.read(chatStoreProvider);
      expect(state.isFailed('u1'), isFalse, reason: '孤儿卡不得把成功 user 行标失败');
      expect(state.failedMessageIds, isEmpty);
    });
  });
}
