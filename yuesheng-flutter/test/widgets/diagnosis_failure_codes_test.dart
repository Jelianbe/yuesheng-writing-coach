// ─────────────────────────────────────────────────────────────
// diagnosis_failure_codes_test — 卡 B（T-20261207-05）阶段二验收
//
// 覆盖 AC1–AC6：
//   AC1 六码各一条：异常/解析结果 → classify → 落库 → MessageList 屏幕断言
//   AC2 reason==null 与 empty_match 均渲染现状文案「未检测到明显问题」
//   AC3 落库失败注入 ⇒ 屏幕恰 1 张失败卡 + 不弹错误条（`error == null`）
//   AC4 聊天面 / 写作面板各一条（同一 ChatStore 契约 + 源码接线断言）
//   AC5 debug 拼机器码 / release 只显示中文短语
//   AC6 SqliteException 必须归 storage_failed，不得归 llm_call_failed
//
// 变异验证：删掉对应分支（classify 的 storage 支 / 卡片的 reason 分支 /
//   发送侧 helper 调用）⇒ 相应用例必红。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/features/chat/message_list.dart';
import 'package:writingcoach/features/writing/writing_coach_panel_store.dart'
    show writingCoachStoreProvider;
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/chat_store.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/widgets/diagnosis_failed_card.dart';

Message _userMessage(String sessionId) => Message(
  id: 'u-$sessionId',
  sessionId: sessionId,
  role: 'user',
  content: '帮我看看这段',
  timestamp: 1700000000,
  messageType: 'chat',
  truncated: 0,
);

Future<void> _pumpMessages(
  WidgetTester tester,
  AppDatabase db,
  List<Message> messages,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        home: Scaffold(
          body: MessageList(
            messages: messages,
            isStreaming: false,
            streamingContent: '',
          ),
        ),
      ),
    ),
  );
}

/// 落库（走真实 insert API）→ 回读 → 渲染 → 断言标题。
Future<void> _seedAndExpect(
  WidgetTester tester,
  String reason,
  String expectedTitle,
) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  final repo = SessionRepository(db);
  final sid = await repo.createBlankSession();
  await repo.addMessage(sid, 'user', '帮我看看这段');
  await insertDiagnosisFailedCard(repo, sid, 1, reason: reason);
  final messages = await repo.listMessages(sid);
  await _pumpMessages(tester, db, messages);

  expect(find.byType(DiagnosisFailedCard), findsOneWidget);
  expect(find.text(expectedTitle), findsOneWidget);
  if (expectedTitle != '未检测到明显问题') {
    expect(find.text('未检测到明显问题'), findsNothing);
  }
}

void main() {
  group('AC1 六码：异常/解析结果 → 分类 → 落库 → 屏幕', () {
    testWidgets('timeout：TimeoutException', (tester) async {
      final reason = classifyDiagnosisFailureError(TimeoutException('idle'));
      expect(reason, kDiagnosisFailureTimeout);
      await _seedAndExpect(tester, reason, '请求超时（timeout）');
    });

    testWidgets('llm_call_failed：DioException（非超时）', (tester) async {
      final reason = classifyDiagnosisFailureError(
        DioException(
          requestOptions: RequestOptions(path: '/x'),
          type: DioExceptionType.connectionError,
        ),
      );
      expect(reason, kDiagnosisFailureLlmCallFailed);
      await _seedAndExpect(tester, reason, '模型调用失败（llm_call_failed）');
    });

    testWidgets('storage_failed：SqliteException', (tester) async {
      final reason = classifyDiagnosisFailureError(
        SqliteException(1, 'no such table: messages'),
      );
      expect(reason, kDiagnosisFailureStorageFailed);
      await _seedAndExpect(tester, reason, '数据保存失败（storage_failed）');
    });

    testWidgets('unknown：不可归类对象', (tester) async {
      final reason = classifyDiagnosisFailureError(Object());
      expect(reason, kDiagnosisFailureUnknown);
      await _seedAndExpect(tester, reason, '诊断没能完成（unknown）');
    });

    testWidgets('parse_failed：解析被拒', (tester) async {
      final reason = classifyParseOutcome(
        rejectReason: 'json_decode_failed',
        syndromeCount: null,
      );
      expect(reason, kDiagnosisFailureParseFailed);
      await _seedAndExpect(tester, reason!, '诊断解析失败（parse_failed）');
    });

    testWidgets('empty_match：零症候 ⇒ legacy 文案（AC2）', (tester) async {
      final reason = classifyParseOutcome(rejectReason: null, syndromeCount: 0);
      expect(reason, kDiagnosisFailureEmptyMatch);
      await _seedAndExpect(tester, reason!, '未检测到明显问题');
    });
  });

  group('AC2 reason==null 兼容', () {
    testWidgets('历史行无 reason 键 ⇒ 旧标题 + 旧副句', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final messages = [
        Message(
          id: 'm1',
          sessionId: 's1',
          role: 'assistant',
          content: jsonEncode({'failureCount': 3}),
          timestamp: 1700000000,
          messageType: 'diagnosis_failed',
          truncated: 0,
        ),
      ];
      await _pumpMessages(tester, db, messages);

      expect(find.text('未检测到明显问题'), findsOneWidget);
      expect(find.text('你可以尝试补充更多写作内容或具体描述遇到的问题。'), findsOneWidget);
    });
  });

  group('AC5 debug / release 双形态', () {
    Widget build({required bool debug}) => MaterialApp(
      home: Scaffold(
        body: DiagnosisFailedCard(
          failureCount: 1,
          reason: kDiagnosisFailureTimeout,
          debugShowReasonCode: debug,
        ),
      ),
    );

    testWidgets('debug：短语（机器码）', (tester) async {
      await tester.pumpWidget(build(debug: true));
      expect(find.text('请求超时（timeout）'), findsOneWidget);
      expect(find.text('请求超时'), findsNothing);
    });

    testWidgets('release：只显示中文短语', (tester) async {
      await tester.pumpWidget(build(debug: false));
      expect(find.text('请求超时'), findsOneWidget);
      expect(find.text('请求超时（timeout）'), findsNothing);
    });
  });

  group('AC6 SqliteException 不得误判（S4-1 反向）', () {
    test('正例：SqliteException → storage_failed', () {
      expect(
        classifyDiagnosisFailureError(
          SqliteException(1, 'no such table: messages'),
        ),
        kDiagnosisFailureStorageFailed,
      );
    });

    test('反例：绝不得归 llm_call_failed', () {
      expect(
        classifyDiagnosisFailureError(
          SqliteException(1, 'no such table: messages'),
        ),
        isNot(kDiagnosisFailureLlmCallFailed),
      );
    });
  });

  group('AC3/AC4 发送失败：两面各恰 1 张失败卡（落库失败注入）', () {
    late AppDatabase broken;

    setUp(() async {
      broken = AppDatabase.forTesting(NativeDatabase.memory());
      await broken.select(broken.sessions).get(); // 先激活连接
      await broken.close(); // 之后读写均抛（模拟整库不可写）
    });

    /// 同一注入、同一断言：落库异常 → 内存态失败卡（恰 1 张）+ 无错误条。
    Future<void> runFace(
      WidgetTester tester,
      ChatStore store,
      String sessionId,
    ) async {
      store.setSessionId(sessionId);
      store.addMessage(_userMessage(sessionId));

      final reason = classifyDiagnosisFailureError(
        SqliteException(1, 'no such table: messages'),
      );
      recordSendFailureCard(
        sessionRepo: SessionRepository(broken),
        sessionId: sessionId,
        reason: reason,
        replaceMessages: store.setMessages,
        addMessage: store.addMessage,
      );
      // fire-and-forget：pump 推进微任务，让它完成插入失败 → 内存态兜底
      await tester.pump();
      await tester.pump();

      final cards = store.state.messages
          .where((m) => m.messageType == 'diagnosis_failed')
          .toList();
      expect(cards, hasLength(1), reason: '恰 1 个失败信号，不是 >=1');
      final payload = DiagnosisFailedCardPayload.fromJson(
        jsonDecode(cards.single.content) as Map<String, dynamic>,
      );
      expect(payload.reason, kDiagnosisFailureStorageFailed);
      expect(store.state.error, isNull, reason: '失败卡已承载失败，不得再弹错误条');

      final renderDb = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(renderDb.close);
      await _pumpMessages(tester, renderDb, store.state.messages);
      expect(find.byType(DiagnosisFailedCard), findsOneWidget);
    }

    testWidgets('聊天面：chatStoreProvider', (tester) async {
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(broken)],
      );
      addTearDown(container.dispose);
      await runFace(
        tester,
        container.read(chatStoreProvider.notifier),
        's-chat',
      );
    });

    testWidgets('写作面板：writingCoachStoreProvider', (tester) async {
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(broken)],
      );
      addTearDown(container.dispose);
      await runFace(
        tester,
        container.read(writingCoachStoreProvider('ch-1').notifier),
        's-panel',
      );
    });

    test('两个对话面 + 诊断面源码都接到同一失败卡出口', () {
      for (final path in [
        'lib/features/chat/chat_teaching_controller.dart',
        'lib/features/writing/writing_coach_panel_chat_runner.dart',
      ]) {
        final src = File(path).readAsStringSync();
        expect(src, contains('onErrorWithReason'), reason: '$path 缺原因码回调');
        expect(src, contains('recordSendFailureCard'), reason: '$path 未接失败卡出口');
      }
      // T-20261224-11：诊断面（教练面板「诊断本章」）同型接线——原因码回调 + 共用登记。
      final diagnosisSrc = File(
        'lib/features/writing/writing_coach_panel_diagnosis_runner.dart',
      ).readAsStringSync();
      expect(
        diagnosisSrc,
        contains('onErrorWithReason'),
        reason: '诊断链缺原因码回调（reason 被丢）',
      );
      expect(
        diagnosisSrc,
        contains('recordSendFailureWithReason'),
        reason: '诊断链未接共用失败登记',
      );
    });
  });
}
