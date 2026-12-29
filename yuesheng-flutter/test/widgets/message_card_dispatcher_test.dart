// ─────────────────────────────────────────────────────────────
// message_card_dispatcher 测试 — 批 E：清理 `suggestion` 死分支错配
//
// 口径：
//   · teacher_suggestion（真实生产者）→ TeacherSuggestionCard；
//   · suggestion（全仓零生产者）→ 不再渲染任何「采纳」卡（返回 null）；
//   · 采纳落库走建议卡「开始练习」→ teacher_suggestion.adopted_at（见
//     teacher_suggestion_card_test #10；不把 teacher 的评语当正文写进章节，R-009）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/widgets/message_card_dispatcher.dart';
import 'package:writingcoach/widgets/teacher_suggestion_card.dart';

Message _msg({required String messageType, required String content}) => Message(
  id: 'm1',
  sessionId: 's1',
  role: 'assistant',
  content: content,
  timestamp: 1700000000,
  messageType: messageType,
  truncated: 0,
);

void main() {
  testWidgets('teacher_suggestion 分派为 TeacherSuggestionCard', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final payload = {
      'suggestionId': 'sug-1',
      'teachingDecision': 'guide',
      'naturalLanguage': '试着自己改这一段。',
      'taskType': 'rewrite',
      'taskDescription': '改写这一段',
      'difficulty': 'medium',
      'evaluationCriteria': ['标准一'],
      'targetSyndromeId': 'P001',
      'targetSyndromeName': '情绪标签化',
      'source': 'diagnosis',
    };
    final card = dispatchMessageCard(
      context: ctx,
      msg: _msg(
        messageType: 'teacher_suggestion',
        content: jsonEncode(payload),
      ),
      isStreamingBubble: false,
    );
    expect(card, isNotNull);
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(home: Scaffold(body: card!)),
      ),
    );
    await tester.pump();
    expect(find.byType(TeacherSuggestionCard), findsOneWidget);
  });

  testWidgets('suggestion 死分支已清理：不再渲染「采纳」卡', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final card = dispatchMessageCard(
      context: ctx,
      msg: _msg(messageType: 'suggestion', content: '这是一段旧类型的建议'),
      isStreamingBubble: false,
    );
    expect(card, isNull, reason: 'suggestion 消息零生产者，不应再有死分支卡片');
  });

  testWidgets('TeacherSuggestionCard 仍可从 content 解析（防误删）', (tester) async {
    final card = TeacherSuggestionCard.fromMessageContent(
      jsonEncode({
        'suggestionId': 'sug-1',
        'teachingDecision': 'guide',
        'naturalLanguage': '试着自己改这一段。',
        'taskType': 'rewrite',
        'taskDescription': '改写这一段',
        'difficulty': 'medium',
        'evaluationCriteria': ['标准一'],
        'source': 'diagnosis',
      }),
    );
    expect(card.payload.suggestionId, 'sug-1');
  });
}
