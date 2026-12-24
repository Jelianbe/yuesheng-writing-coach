// ─────────────────────────────────────────────────────────────
// observation_backfill_refresh_test — T-20261224-01 宿主自更新集成
//
// 面：写作教练面板面（WritingCoachPanel；聊天面 chat_page 同型接线，见 §4 回执）。
//
// 覆盖：
//  AC1 回填落定后 ≤1s 当前卡自更新（T0=置脏时刻，T1=首帧呈现剧情层）。
//  AC2 静置 60s store 层 listMessages 对应水合次数增量为 0（事件驱动，无轮询）。
//  AC3 unavailable 落库：不出空层占位、不渲染剧情层计数。
//  AC4 自更新后 store 内消息与 DB 行逐字一致（等价重进章节取数）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/chat_store.dart';
import 'package:writingcoach/providers/observation_backfill_signal.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

import '../helpers/mock_secure_storage.dart';

/// 计数 ChatStore：统计水合（setMessages）次数，供 AC2 静置增量判定。
class _CountingStore extends ChatStore {
  int setMessagesCalls = 0;

  @override
  void setMessages(List<Message> messages) {
    setMessagesCalls++;
    super.setMessages(messages);
  }
}

DiagnosisSummaryCardPayload _absentPayload() => DiagnosisSummaryCardPayload(
  conclusion: '首轮结论',
  diagnosisId: 'msg-1',
  keepCount: 0,
  watchCount: 0,
  styleCount: 0,
  observationStatus: kObservationStatusAbsent,
);

DiagnosisSummaryCardPayload _presentPayload() => DiagnosisSummaryCardPayload(
  conclusion: '首轮结论',
  diagnosisId: 'msg-1',
  keepCount: 1,
  watchCount: 0,
  styleCount: 0,
  observations: const [
    DiagnosisObservationCard(
      dimension: 'character_agency',
      dimensionName: '人物能动性',
      phenomenon: '回填现象，出现两处',
      evidence: ['雨夜，主角独自走在长街上'],
      readerImpact: '读者难以代入',
      tier: 'keep',
    ),
  ],
);

DiagnosisSummaryCardPayload _unavailablePayload() =>
    DiagnosisSummaryCardPayload(
      conclusion: '首轮结论',
      diagnosisId: 'msg-1',
      keepCount: 0,
      watchCount: 0,
      styleCount: 0,
      observationStatus: kObservationStatusUnavailable,
      observationIssue: kObservationIssueError,
    );

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late String chapterId;
  late String msId;
  late String sessionId;
  late _CountingStore store;

  const longContent =
      '这是一个大雪纷飞的夜晚，北风呼啸着穿过空旷的原野，'
      '远处的山峦在暮色中显得格外孤寂。一位旅人独自走在雪地里，'
      '身后留下一串深深浅浅的脚印，很快又被新雪覆盖。'
      '他裹紧了身上的斗篷，目光投向远方那点若隐若现的灯火。';

  Future<void> _seedSummary(DiagnosisSummaryCardPayload payload) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'summary-1',
            sessionId: sessionId,
            role: 'assistant',
            content: jsonEncode(payload.toJson()),
            messageType: const Value('diagnosis_summary'),
          ),
        );
  }

  Future<DiagnosisSummaryCardPayload> _readDbSummary() async {
    final msgs = await SessionRepository(db).listMessages(sessionId);
    final row = msgs.firstWhere((m) => m.messageType == 'diagnosis_summary');
    return DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(row.content) as Map<String, dynamic>,
    );
  }

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final secureStorage = MockSecureStorage()..install();
    addTearDown(secureStorage.uninstall);
    await AIAccountRepository(db).createAccount(
      name: 'test',
      baseUrl: 'https://api.example.com',
      model: 'test-model',
      apiKey: 'sk-test-key',
    );
    msId = await ManuscriptRepository(db).createManuscript(title: '测试作品');
    chapterId = await ChapterRepository(
      db,
    ).createChapter(msId, title: '第一章：启程', content: longContent);
    sessionId = await SessionRepository(db).createBlankSession();
    await (db.update(db.sessions)..where((t) => t.id.equals(sessionId))).write(
      SessionsCompanion(manuscriptId: Value(msId), chapterId: Value(chapterId)),
    );

    store = _CountingStore();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        writingCoachStoreProvider.overrideWith((ref, id) => store),
      ],
    );
  });

  tearDown(() {
    container.dispose();
    db.close();
  });

  Widget _buildPanel() => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: WritingCoachPanel(
          chapterId: chapterId,
          manuscriptId: msId,
          chapterTitle: '第一章：启程',
          onClose: () {},
        ),
      ),
    ),
  );

  testWidgets('AC1：回填置脏后 ≤1s 当前卡自更新出现剧情层', (tester) async {
    await _seedSummary(_absentPayload());
    await tester.pumpWidget(_buildPanel());
    await tester.pumpAndSettle();

    // bootstrap 水合后首帧仍是 absent 空态。
    expect(find.byKey(kPlotAbsentKey), findsOneWidget);
    expect(find.text('值得保留 1'), findsNothing);

    // DB 行翻 present（模拟回填落库），随后置脏信号。
    await SessionRepository(
      db,
    ).updateMessageContent('summary-1', jsonEncode(_presentPayload().toJson()));

    final t0 = DateTime.now().millisecondsSinceEpoch;
    container.read(observationBackfillSignalProvider.notifier).state =
        observationBackfillRecord(messageId: 'summary-1', sessionId: sessionId);
    await tester.pump();
    final t1 = DateTime.now().millisecondsSinceEpoch;

    expect(find.text('值得保留 1'), findsOneWidget);
    expect(find.byKey(kPlotAbsentKey), findsNothing);
    expect(t1 - t0, lessThanOrEqualTo(1000), reason: 'T1−T0 ≤ 1s（不含回填自身耗时）');
    // 读数留档（AC1）：T0=置脏时刻，T1=首帧呈现剧情层时刻。
    debugPrint('[T-20261224-01 AC1] T0=$t0 T1=$t1 diff=${t1 - t0}ms');
  });

  testWidgets('AC4：自更新后 store 消息与 DB 行逐字一致（等价重进章节）', (tester) async {
    await _seedSummary(_absentPayload());
    await tester.pumpWidget(_buildPanel());
    await tester.pumpAndSettle();

    await SessionRepository(
      db,
    ).updateMessageContent('summary-1', jsonEncode(_presentPayload().toJson()));
    container.read(observationBackfillSignalProvider.notifier).state =
        observationBackfillRecord(messageId: 'summary-1', sessionId: sessionId);
    await tester.pumpAndSettle();

    final dbPayload = await _readDbSummary();
    final storeRow = store.state.messages.firstWhere(
      (m) => m.messageType == 'diagnosis_summary',
    );
    final storePayload = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(storeRow.content) as Map<String, dynamic>,
    );

    expect(storePayload.conclusion, dbPayload.conclusion);
    expect(storePayload.keepCount, dbPayload.keepCount);
    expect(storePayload.observations.length, dbPayload.observations.length);
    expect(
      storePayload.observations.first.phenomenon,
      dbPayload.observations.first.phenomenon,
    );
  });

  testWidgets('AC3：unavailable 落库不出空层占位、不渲染剧情层计数', (tester) async {
    await _seedSummary(_unavailablePayload());
    await tester.pumpWidget(_buildPanel());
    await tester.pumpAndSettle();

    // 失败态 Key 出现；无数据空态 Key 与计数行均不出现。
    expect(find.byKey(kPlotErrorKey), findsOneWidget);
    expect(find.byKey(kPlotAbsentKey), findsNothing);
    expect(find.text('值得保留 1'), findsNothing);
    expect(find.text('需要留意 1'), findsNothing);
  });

  testWidgets('AC2：静置 60s 水合次数增量为 0（无轮询）', (tester) async {
    await _seedSummary(_presentPayload());
    await tester.pumpWidget(_buildPanel());
    await tester.pumpAndSettle();

    final baseline = store.setMessagesCalls;
    await tester.pump(const Duration(seconds: 60));
    expect(store.setMessagesCalls, baseline, reason: '静置期间不得有周期水合（事件驱动，无轮询）');
    // 读数留档（AC2）：静置前后水合次数必须相等。
    debugPrint(
      '[T-20261224-01 AC2] baseline=$baseline after=${store.setMessagesCalls}',
    );
  });
}
