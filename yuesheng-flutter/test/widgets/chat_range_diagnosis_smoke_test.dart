// ─────────────────────────────────────────────────────────────
// chat_range_diagnosis_smoke_test — 「发送→接住→落到 run」的链路冒烟
//
// 为什么要有这个文件（2026-12-27）：范围诊断四批代码全是单元/链路级验证，
// 加接线后**一次都没在真实 widget 树上跑过**。而当时读码就抓出一个静默失效：
// 分流钩子拿原始文本判命令，用户真发的 `@《书名》诊断` 永远不命中。
// 这类 bug 单元测试绿、analyze 干净、门禁全过，只有「整棵树跑一次」能露头。
//
// 本文件验的是**打通**，不是**判得准**：
//   ① 书级会话里发「诊断」⇒ 被范围诊断接住，**user 消息照常落库、输入框立即清空**
//      （2026-12-29 修正旧断言：旧版「不产生 user 气泡」正是用户消息卡在输入框的根因）；
//   ② 接住的证据是 DB 事实：`app_state` 出现 `diagnosis_run:<sessionId>` 行，
//      且 run.chapterIds 覆盖全书 3 章。
// 模型侧不联网（flutter_test 里 HTTP 被拦）⇒ 逐章调用必然失败，run 落 paused，
// 这正好是「接住且知道在哪停下」的形态；真模型质量验证另做。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/features/chat/chat_page.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/services/llm_client.dart';

import '../helpers/mock_last_session_storage.dart';
import '../helpers/seed_api_configured.dart';

const _book = '''
第一章 启程
他在雨里站了很久，等一个不会来的人。街灯把他的影子拉得很长。

第二章 入城
城门在黄昏关闭。他把手按在门钉上，铁是凉的，像他母亲的手。

第三章 夜谈
客栈的火盆快灭了。她说，你走错路了，往东才是你要去的地方。
''';

/// 测试替身：不联网，诊断调用立即失败（不触发退避睡眠、不挂在平台通道上）。
/// 本冒烟只验「命令被范围诊断接住 + run 落库」，模型质量不在此验证。
class _FailingLlmClient extends LlmClient {
  _FailingLlmClient() : super(null, null, () async => null);

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    throw Exception('smoke-test: LLM 不可用（单测不联网）');
  }
}

Widget _buildChatPage(AppDatabase db) => ProviderScope(
  overrides: [
    appDatabaseProvider.overrideWithValue(db),
    lastSessionStorageProvider.overrideWithValue(MemoryLastSessionStorage()),
    llmClientProvider.overrideWithValue(_FailingLlmClient()),
  ],
  child: const MaterialApp(home: ChatPage()),
);

Future<void> _importThreeChapters(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.add));
  await tester.pumpAndSettle();
  await tester.tap(find.text('上传作品'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('粘贴文本'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('work-import-paste-field')),
    _book,
  );
  await tester.tap(find.text('确认导入'));
  await tester.pumpAndSettle();
  // 成功弹层：「稍后再说」只关弹层，不触发单章诊断
  await tester.tap(find.text('稍后再说'));
  await tester.pumpAndSettle();
}

Future<String?> _runRow(AppDatabase db) async {
  final rows = await db.select(db.appStates).get();
  for (final r in rows) {
    if (r.key.startsWith('diagnosis_run:')) return r.value;
  }
  return null;
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await seedApiConfigured(db);
  });

  tearDown(() async => db.close());

  testWidgets('书级会话发「诊断」⇒ 被范围诊断接住，落 run 行，user 气泡落库且输入框清空', (tester) async {
    await AppStateRepository(db).setQuestionnaireCompleted(true);
    await tester.pumpWidget(_buildChatPage(db));
    await tester.pumpAndSettle();

    await _importThreeChapters(tester);
    final usersBefore = (await db.select(db.messages).get())
        .where((m) => m.role == 'user')
        .length;

    // 发送「诊断」——注意不能带 @，widget 测试里 @ 会先弹引用选择器
    await tester.enterText(find.byType(TextField), '诊断');
    await tester.pump();
    await tester.tap(find.widgetWithIcon(FilledButton, Icons.arrow_upward));
    await tester.pumpAndSettle(const Duration(milliseconds: 500));

    // ① 回到原有对话流：user 消息落库（+1），输入框立即清空
    final usersAfter = (await db.select(db.messages).get())
        .where((m) => m.role == 'user')
        .toList();
    expect(
      usersAfter.length,
      usersBefore + 1,
      reason: '「诊断」被范围分流接管也必须写 user 气泡，否则用户消息凭空消失',
    );
    expect(usersAfter.last.content, '诊断');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text ?? '',
      isEmpty,
      reason: '范围诊断开跑后输入框必须立即清空，不许残留「诊断」像没发出去',
    );

    // ② 接住的 DB 事实：run 行存在且覆盖全书 3 章
    final raw = await _runRow(db);
    expect(raw, isNotNull, reason: '接住后必须留下 diagnosis_run 行，否则「跑到哪」无从恢复');
    expect(raw!.contains('"fromNo":1'), isTrue);
    final run = raw;
    final chapterIds = RegExp(
      r'"chapterIds":\[(.*?)\]',
    ).firstMatch(run)?.group(1);
    expect(chapterIds, isNotNull);
    expect(
      chapterIds!.split(',').where((s) => s.trim().isNotEmpty).length,
      3,
      reason: '三章都该进范围（分母 = 3）',
    );
  });
}
