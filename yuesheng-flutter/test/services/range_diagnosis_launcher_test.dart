// ─────────────────────────────────────────────────────────────
// range_diagnosis_launcher 测试 — 「书 → 范围 → run」这一段
//
// 守四条口径：
//   1. 免打扰线内（≤3 章且 ≤1.2 万字）直接跑全书，**不弹确认**；
//   2. 超线必须问；用户说不上就不跑（不偷偷退回前几章）；
//   3. 用户填的起止非法 ⇒ 按放弃处理；
//   4. 没有可诊断的正文 ⇒ nothingToRun，不建 run（别谎称已开始）。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/services/chapter_diagnosis_service.dart';
import 'package:writingcoach/services/diagnosis_run.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/range_diagnosis_launcher.dart';
import 'package:writingcoach/services/range_diagnosis_runner.dart';

/// 短文路线不会碰模型；长文也不该真调（本轮全部用短文夹具）。
class _DeadLlmClient implements LlmClient {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('测试不该发模型请求：${invocation.memberName}');
}

/// 单章诊断替身：不碰模型，按工厂返预定路线；记录被诊断的章供抛错口径断言。
class _StubDiagnosisService extends ChapterDiagnosisService {
  final ChapterDiagnosisOutcome Function() outcomeFactory;
  final List<Chapter> diagnosed = [];
  final List<({String refType, String refId})?> refs = [];

  _StubDiagnosisService({
    required super.db,
    required super.llmClient,
    required super.commit,
    required super.applyDisabled,
    required this.outcomeFactory,
  });

  @override
  Future<ChapterDiagnosisOutcome> diagnose({
    required Chapter chapter,
    required String sessionId,
    void Function(String delta)? onDelta,
    bool forceChunked = false,
    ({String refType, String refId})? targetRef,
  }) async {
    diagnosed.add(chapter);
    refs.add(targetRef);
    return outcomeFactory();
  }
}

/// 首章诊断挂在闸门上的替身：第一章不返回前，第二章不该被发起。
class _BlockingStub extends ChapterDiagnosisService {
  final List<Chapter> diagnosed = [];
  final Completer<void>? gate;

  _BlockingStub({
    required super.db,
    required super.llmClient,
    required super.commit,
    required super.applyDisabled,
    this.gate,
  });

  @override
  Future<ChapterDiagnosisOutcome> diagnose({
    required Chapter chapter,
    required String sessionId,
    void Function(String delta)? onDelta,
    bool forceChunked = false,
    ({String refType, String refId})? targetRef,
  }) async {
    diagnosed.add(chapter);
    if (gate != null && diagnosed.length == 1) await gate!.future;
    return const ChapterDiagnosisOutcome(route: ChapterDiagnosisRoute.chunked);
  }
}

const _chunkedOutcome = ChapterDiagnosisOutcome(
  route: ChapterDiagnosisRoute.chunked,
);

void main() {
  late AppDatabase db;
  late String msId;
  late ChapterRepository chRepo;
  late DiagnosisRunStore store;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    msId = await ManuscriptRepository(db).createManuscript(title: '测试书');
    chRepo = ChapterRepository(db);
    store = DiagnosisRunStore(db);
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's1', manuscriptId: Value(msId)));
  });

  tearDown(() async => db.close());

  Future<List<String>> seed(int n, {int words = 40}) async {
    final ids = <String>[];
    for (var i = 0; i < n; i++) {
      ids.add(
        await chRepo.createChapter(
          msId,
          title: '第${i + 1}章',
          content: '正' * words,
        ),
      );
    }
    return ids;
  }

  RangeDiagnosisLauncher launcher() => RangeDiagnosisLauncher(
    db: db,
    store: store,
    service: _StubDiagnosisService(
      db: db,
      llmClient: _DeadLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {},
      applyDisabled: (_) {},
      outcomeFactory: () => _chunkedOutcome,
    ),
  );

  test('正文过短：仍真跑，scope 标记 isShort（判词只作参考）', () async {
    await seed(3, words: 20); // 总字数 60 < kScopeMinWords(300)
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
    );

    expect(r.isRan, isTrue);
    expect(r.scope!.isShort, isTrue, reason: '总字数低于短章阈值必须标记');
    expect(r.outcome!.isCompleted, isTrue);
  });

  test('免打扰线内：直接跑全书，不问范围', () async {
    await seed(3);
    var asked = 0;
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async {
        asked++;
        return null;
      },
    );

    expect(asked, 0, reason: '3 章 / 小字数不许弹确认卡');
    expect(r.isRan, isTrue);
    expect(r.scope!.fromNo, 1);
    expect(r.scope!.toNo, 3);
    expect(r.outcome!.isCompleted, isTrue);
  });

  test('超阈值：问了用户说不上 ⇒ 不跑、不建 run', () async {
    await seed(5);
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async {
        expect(scope.chapterCount, 5, reason: '默认范围就是整本，不许偷偷收窄');
        return null;
      },
    );

    expect(r.kind, RangeLaunchKind.cancelled);
    expect(await store.load('s1'), isNull, reason: '放弃时不许留下一个「在跑」的 run');
  });

  test('超阈值：用户选第 2–3 章 ⇒ run 只含这两章', () async {
    final ids = await seed(5);
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => (fromNo: 2, toNo: 3),
    );

    expect(r.isRan, isTrue);
    expect(r.outcome!.run.chapterIds, [ids[1], ids[2]]);
    expect(r.scope!.label, contains('第 2–3 章'));
    expect(r.outcome!.run.rangeLabel, '第 2–3 章');
  });

  test('超阈值：起止非法（0–99）⇒ 按放弃处理，不退回前几章', () async {
    await seed(5);
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => (fromNo: 0, toNo: 99),
    );

    expect(r.kind, RangeLaunchKind.cancelled);
    expect(await store.load('s1'), isNull);
  });

  test('没有可诊断正文 ⇒ nothingToRun，不建 run', () async {
    await chRepo.createChapter(msId, title: '空章', content: '   ');
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
    );

    expect(r.kind, RangeLaunchKind.nothingToRun);
    expect(await store.load('s1'), isNull);
  });

  test('空正文章不进范围：分母不会被空章撑大', () async {
    final ids = await seed(2);
    await chRepo.createChapter(msId, title: '空章', content: '');
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
    );

    expect(r.scope!.chapterCount, 2);
    expect(r.outcome!.run.chapterIds, ids);
  });

  test('跑中按停 ⇒ cancelled，已跑章保留在 run 里', () async {
    await seed(3);
    var done = 0;
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
      shouldStop: () => ++done > 1,
    );

    expect(r.outcome!.kind, RangeRunOutcomeKind.cancelled);
    expect(r.outcome!.run.doneCount, greaterThan(0));
    expect((await store.load('s1'))!.doneCount, r.outcome!.run.doneCount);
  });

  test(
    'service 仍回 teaching 路线 ⇒ 抛错，runner 走 failed/paused，不 completed（不假绿）',
    () async {
      await seed(2);
      final stub = _StubDiagnosisService(
        db: db,
        llmClient: _DeadLlmClient(),
        commit:
            ({
              required String sessionId,
              required String fullContent,
              String? chapterContent,
              dynamic discovery,
              dynamic chunkBreakdown,
              String? targetRefType,
              String? targetRefId,
            }) async {},
        applyDisabled: (_) {},
        outcomeFactory: () => const ChapterDiagnosisOutcome(
          route: ChapterDiagnosisRoute.teaching,
        ),
      );
      final launcher = RangeDiagnosisLauncher(
        db: db,
        store: store,
        service: stub,
      );

      final r = await launcher.launch(
        sessionId: 's1',
        manuscriptId: msId,
        askRange: (scope) async => null,
      );

      expect(r.isRan, isTrue);
      expect(r.outcome!.kind, RangeRunOutcomeKind.failed);
      expect(r.outcome!.run.status, DiagnosisRunStatus.paused);
      expect(r.outcome!.isCompleted, isFalse);
      expect(stub.diagnosed.length, 1, reason: '第一章教学链即抛错，不该继续跑第二章');
    },
  );

  test('跑批传给服务的 targetRef 是章节 ref（不回落会话作品引用）', () async {
    final ids = await seed(3);
    final stub = _StubDiagnosisService(
      db: db,
      llmClient: _DeadLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {},
      applyDisabled: (_) {},
      outcomeFactory: () => _chunkedOutcome,
    );
    final launcher = RangeDiagnosisLauncher(
      db: db,
      store: store,
      service: stub,
    );

    final r = await launcher.launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
    );

    expect(r.outcome!.isCompleted, isTrue);
    expect(stub.diagnosed.length, 3);
    for (var i = 0; i < 3; i++) {
      expect(stub.refs[i]?.refType, 'chapter', reason: '判词必须落在章节上');
      expect(stub.refs[i]?.refId, ids[i]);
    }
  });

  test('串行：第一章收尾返回后，第二章才开始诊断', () async {
    await seed(3);
    final gate = Completer<void>();
    final stub = _BlockingStub(
      db: db,
      llmClient: _DeadLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {},
      applyDisabled: (_) {},
      gate: gate,
    );
    final launcher = RangeDiagnosisLauncher(
      db: db,
      store: store,
      service: stub,
    );

    final launched = launcher.launch(
      sessionId: 's1',
      manuscriptId: msId,
      askRange: (scope) async => null,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(stub.diagnosed.length, 1, reason: '第一章还没收尾，第二章不该开始');

    gate.complete();
    final r = await launched;
    expect(r.outcome!.isCompleted, isTrue);
    expect(stub.diagnosed.length, 3);
  });

  test('指定单章（onlyChapterId）：5 章书里只跑指定第 2 章，且不问整本范围', () async {
    final ids = await seed(5);
    var asked = 0;
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      onlyChapterId: ids[1],
      askRange: (scope) async {
        asked++;
        return null;
      },
    );

    expect(asked, 0, reason: '用户明确点名某一章时，不许再弹整本范围确认卡');
    expect(r.isRan, isTrue);
    expect(r.scope!.fromNo, 2);
    expect(r.scope!.toNo, 2);
    expect(r.outcome!.run.chapterIds, [ids[1]]);
  });

  test('指定单章但 chapterId 不存在 ⇒ nothingToRun，绝不退回整本', () async {
    await seed(3);
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      onlyChapterId: 'no-such-chapter',
      askRange: (scope) async => (fromNo: 1, toNo: 3),
    );

    expect(r.kind, RangeLaunchKind.nothingToRun);
    expect(await store.load('s1'), isNull);
  });

  test('指定单章但该章正文为空 ⇒ nothingToRun，绝不退回整本', () async {
    await seed(3);
    final emptyId = await chRepo.createChapter(
      msId,
      title: '第4章 空章',
      content: '   ',
    );
    final r = await launcher().launch(
      sessionId: 's1',
      manuscriptId: msId,
      onlyChapterId: emptyId,
      askRange: (scope) async => (fromNo: 1, toNo: 3),
    );

    expect(r.kind, RangeLaunchKind.nothingToRun);
    expect(await store.load('s1'), isNull);
  });
}
