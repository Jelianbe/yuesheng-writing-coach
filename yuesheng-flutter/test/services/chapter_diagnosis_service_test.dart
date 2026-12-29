// ─────────────────────────────────────────────────────────────
// chapter_diagnosis_service 测试 — 抽出来的这一层不许改变原有两条路的语义
//
// 守住三件事：
//   1. 短文（正文 ≤ 分块阈值）⇒ route=teaching，位次照旧透传（老师链要用）；
//   2. 分块阈值判定沿用 `kDiagnosisChunkThreshold`，服务不另立门槛；
//   3. 服务不依赖 UI：onDelta 不传时不炸；取料失败降级成空串/空集而不抛。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/services/chapter_diagnosis_service.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/progressive_diagnosis.dart';

/// 永不发请求的假客户端：短文路线不会碰它，长文路线的断言也不该真调模型。
class _DeadLlmClient implements LlmClient {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('测试不该发模型请求：${invocation.memberName}');
}

/// 走通分块链的假客户端：分片返一条真实笔记（批 B 合并前闸要求：全片零笔记
/// 的短章会按 too_short 拦截，不再调 merge），merge 返一条空判词的标准 JSON。
/// 仅用于 forceChunked 强制分块这条线的接线断言，不花真模型钱。
class _ChunkedLlmClient extends LlmClient {
  int chatCalls = 0;
  int streamCalls = 0;

  @override
  Future<String> chatCompletion(
    List<ChatMessage> messages, {
    int? maxTokens,
    Map<String, dynamic>? extraBody,
    CancelToken? cancelToken,
  }) async {
    chatCalls++;
    return '{"notes":[{"syndromeId":"P001","description":"情绪标签化",'
        '"evidence":["短正文"],"severity":"L1"}]}';
  }

  @override
  Future<void> streamChat(
    List<ChatMessage> messages,
    void Function(LlmStreamResponse response) callback, {
    CancelToken? cancelToken,
    Map<String, dynamic>? extraBody,
  }) async {
    streamCalls++;
    callback(
      const LlmStreamResponse(
        content:
            '诊断完成。[YS_DIAGNOSIS]{"syndromes":[],"suggested_actions":[]}[/YS_DIAGNOSIS]',
        isDone: false,
      ),
    );
    callback(const LlmStreamResponse(content: '', isDone: true));
  }
}

void main() {
  late AppDatabase db;
  late String msId;
  late ChapterRepository chRepo;
  late List<String> ids;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    msId = await ManuscriptRepository(db).createManuscript(title: '测试书');
    chRepo = ChapterRepository(db);
    ids = [];
    for (var i = 0; i < 3; i++) {
      ids.add(
        await chRepo.createChapter(
          msId,
          title: '第${i + 1}章',
          content: '短正文' * 10,
        ),
      );
    }
    await db
        .into(db.sessions)
        .insert(SessionsCompanion.insert(id: 's1', manuscriptId: Value(msId)));
  });

  tearDown(() async => db.close());

  ChapterDiagnosisService service({List<Set<String>>? applied}) =>
      ChapterDiagnosisService(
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
            }) async => throw StateError('短文路线不该走分块落库'),
        applyDisabled: (s) => applied?.add(s),
      );

  test('短文 ⇒ route=teaching，位次照旧给老师链', () async {
    final chapter = (await chRepo.getChapter(ids[1]))!;
    expect(
      chapter.content.length <= kDiagnosisChunkThreshold,
      isTrue,
      reason: '前提：这篇是短文',
    );

    final outcome = await service().diagnose(chapter: chapter, sessionId: 's1');

    expect(outcome.route, ChapterDiagnosisRoute.teaching);
    expect(outcome.position, isNotNull);
    expect(outcome.position!.order, 2, reason: '第 2 章的位置必须由仓库解析，不许恒为 1');
    expect(outcome.position!.total, 3);
  });

  test('onDelta 不传也不炸（范围诊断跑批时不往聊天消息里写）', () async {
    final chapter = (await chRepo.getChapter(ids[0]))!;
    final outcome = await service().diagnose(
      chapter: chapter,
      sessionId: 's1',
      onDelta: null,
    );
    expect(outcome.route, ChapterDiagnosisRoute.teaching);
  });

  test('诊断偏好里的禁用症候会被灌进请求侧（空偏好 ⇒ 空集也要灌）', () async {
    final applied = <Set<String>>[];
    final chapter = (await chRepo.getChapter(ids[0]))!;
    await service(applied: applied).diagnose(chapter: chapter, sessionId: 's1');
    expect(applied.length, 1, reason: '每次诊断都要按当前偏好重灌一次');
  });

  test('forceChunked=true 短文强制走分块链 ⇒ route=chunked 并落库', () async {
    final committed = <String>[];
    final llm = _ChunkedLlmClient();
    final svc = ChapterDiagnosisService(
      db: db,
      llmClient: llm,
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async => committed.add(sessionId),
      applyDisabled: (_) {},
    );
    final chapter = (await chRepo.getChapter(ids[0]))!;
    expect(
      chapter.content.length <= kDiagnosisChunkThreshold,
      isTrue,
      reason: '前提：这篇是短文',
    );

    final outcome = await svc.diagnose(
      chapter: chapter,
      sessionId: 's1',
      forceChunked: true,
    );

    expect(outcome.route, ChapterDiagnosisRoute.chunked);
    expect(committed, ['s1'], reason: '分块链结果必须落库，不许落空');
    expect(llm.chatCalls, greaterThan(0), reason: '分片分析必须真发请求');
    expect(llm.streamCalls, 1, reason: 'merge 必须真发一次请求');
  });

  test('显式 targetRef 透传到 commit（章节 ref 不被丢掉）', () async {
    final refs = <({String? type, String? id})>[];
    final svc = ChapterDiagnosisService(
      db: db,
      llmClient: _ChunkedLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {
            refs.add((type: targetRefType, id: targetRefId));
          },
      applyDisabled: (_) {},
    );
    final chapter = (await chRepo.getChapter(ids[0]))!;

    await svc.diagnose(
      chapter: chapter,
      sessionId: 's1',
      forceChunked: true,
      targetRef: (refType: 'chapter', refId: chapter.id),
    );

    expect(refs.single.type, 'chapter');
    expect(refs.single.id, chapter.id);
  });

  test('不传 targetRef 时 commit 侧收到 null（chat 单章老路径回落会话解析）', () async {
    final refs = <({String? type, String? id})>[];
    final svc = ChapterDiagnosisService(
      db: db,
      llmClient: _ChunkedLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {
            refs.add((type: targetRefType, id: targetRefId));
          },
      applyDisabled: (_) {},
    );
    final chapter = (await chRepo.getChapter(ids[0]))!;

    await svc.diagnose(chapter: chapter, sessionId: 's1', forceChunked: true);

    expect(refs.single.type, isNull);
    expect(refs.single.id, isNull);
  });

  test('串行不变量：commit（含其收尾尾任务）完成前，diagnose 不返回', () async {
    final committed = Completer<void>();
    var commitInvoked = false;
    final svc = ChapterDiagnosisService(
      db: db,
      llmClient: _ChunkedLlmClient(),
      commit:
          ({
            required String sessionId,
            required String fullContent,
            String? chapterContent,
            dynamic discovery,
            dynamic chunkBreakdown,
            String? targetRefType,
            String? targetRefId,
          }) async {
            commitInvoked = true;
            await committed.future;
          },
      applyDisabled: (_) {},
    );
    final chapter = (await chRepo.getChapter(ids[0]))!;

    var returned = false;
    final pending = svc
        .diagnose(chapter: chapter, sessionId: 's1', forceChunked: true)
        .then((outcome) {
          returned = true;
          return outcome;
        });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(commitInvoked, isTrue);
    expect(returned, false, reason: 'commit 收尾没完，diagnose 不该返回');

    committed.complete();
    final outcome = await pending;
    expect(returned, true);
    expect(outcome.route, ChapterDiagnosisRoute.chunked);
  });

  test('取料降级：无历史/无活跃问题时返空串与空集，不抛', () async {
    final svc = service();
    expect(await svc.loadSyndromeHistorySection('s1'), '');
    expect(await svc.activeSyndromeIds('s1'), isEmpty);
    expect(
      await svc.structureProfileText((await chRepo.getChapter(ids[0]))!),
      '',
    );
    expect(await svc.mergeTemperature(), isNull, reason: '灵活档 ⇒ null ⇒ 请求体不变');
  });
}
