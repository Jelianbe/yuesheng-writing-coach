// ─────────────────────────────────────────────────────────────
// chapter_recap_wiring_test — 摘要层接线的机器判据（T-20261220-03）
//
// 覆盖舰长本批六项里的五项（第六项「额度记账」靠真机跑，不在单测里）：
//   · 单章**恰好 1 次** completer 调用（不拆块、不重复）；
//   · 正文 > 4000 字 ⇒ skip（不调用模型、不写摘要 key）；
//   · 正文未变 ⇒ 幂等跳过（省计费）；变了 ⇒ 重生成且旧摘要先变 stale；
//   · 失败不写摘要 key（非瞬时失败不重试；瞬时失败重试 1 次）；
//   · 前序摘要 ≤ 1200 字（截断整章丢弃更老者，并记 prior_truncated_from）；
//   · 不做 backfill：只给目标章写 key，别的章不会有摘要。
//
// 全部用内存库 + 假 completer，**零网络、零真模型**。
// ─────────────────────────────────────────────────────────────

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/chapter_scoped_keys.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/services/chapter_recap_wiring.dart';
import 'package:writingcoach/types/llm_types.dart';

/// 假补全器：记录调用与入参，按队列返回（队列空则返回默认文本）。
class _FakeCompleter {
  _FakeCompleter({this.defaultText = '摘要文本'});

  final String defaultText;
  final List<List<ChatMessage>> calls = <List<ChatMessage>>[];
  final List<Exception> failures = <Exception>[];

  int get callCount => calls.length;

  Future<String> call(List<ChatMessage> messages, {int? maxTokens}) async {
    calls.add(messages);
    if (failures.isNotEmpty) {
      final f = failures.removeAt(0);
      throw f;
    }
    return defaultText;
  }
}

String _userPrompt(List<ChatMessage> messages) =>
    messages.firstWhere((m) => m.role == 'user').content;

void main() {
  late AppDatabase db;
  late AppStateRepository appState;
  late ChapterRepository chapters;
  late ManuscriptRepository manuscripts;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appState = AppStateRepository(db);
    chapters = ChapterRepository(db);
    manuscripts = ManuscriptRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  ChapterRecapWiring wiringWith(
    _FakeCompleter fake, {
    DateTime Function()? clock,
  }) => ChapterRecapWiring(
    appState: appState,
    chapterRepo: chapters,
    completer: fake.call,
    modelName: 'fake-model',
    logger: (_) {},
    clock: clock,
  );

  test('单章恰好 1 次调用并落两条 key；读回 not stale', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '第一章正文');
    final fake = _FakeCompleter(defaultText: '第一章梗概');

    final outcome = await wiringWith(fake).generateForChapter(ch);

    expect(outcome, RecapOutcome.generated);
    expect(fake.callCount, kRecapMaxCallsPerChapter, reason: '单章只许 1 次调用');
    expect(await appState.getValue(chapterRecapKey(ch)), isNotNull);
    expect(await appState.getValue(chapterRecapMetaKey(ch)), isNotNull);

    final view = await wiringWith(fake).readRecap(ch);
    expect(view, isNotNull);
    expect(view!.text, '第一章梗概');
    expect(view.isStale, isFalse);
  });

  test('正文未变 ⇒ 幂等跳过（不再调用模型）', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '正文');
    final fake = _FakeCompleter();

    await wiringWith(fake).generateForChapter(ch);
    final again = await wiringWith(fake).generateForChapter(ch);

    expect(again, RecapOutcome.skippedUnchanged);
    expect(fake.callCount, 1, reason: '正文没变就重算 = 白烧一次钱');
  });

  test('正文改过 ⇒ 旧摘要变 stale；重跑才重新生成', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '旧正文');
    final fake = _FakeCompleter(defaultText: '旧梗概');
    await wiringWith(fake).generateForChapter(ch);

    await chapters.saveChapterContent(ch, '新正文，比原来长一点点');
    final staleView = await wiringWith(fake).readRecap(ch);
    expect(staleView!.isStale, isTrue, reason: '正文变了摘要没重算 ⇒ 必须灰态');

    final outcome = await wiringWith(fake).generateForChapter(ch);
    expect(outcome, RecapOutcome.generated);
    expect(fake.callCount, 2);
    expect((await wiringWith(fake).readRecap(ch))!.isStale, isFalse);
  });

  test('正文 >4000 字 ⇒ skip：不调用模型、不写摘要 key，只写 meta', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final longText = '字' * 4001;
    final ch = await chapters.createChapter(
      ms,
      title: '超长章',
      content: longText,
    );
    final fake = _FakeCompleter();

    final outcome = await wiringWith(fake).generateForChapter(ch);

    expect(outcome, RecapOutcome.skippedTooLong);
    expect(fake.callCount, 0, reason: '超长必须 skip，不许拆块多次调用');
    expect(await appState.getValue(chapterRecapKey(ch)), isNull);
    expect(
      await appState.getValue(chapterRecapMetaKey(ch)),
      contains('skipped_too_long'),
    );
  });

  test('正文为空 ⇒ skip，且不写摘要 key', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '空章', content: '   ');
    final fake = _FakeCompleter();

    final outcome = await wiringWith(fake).generateForChapter(ch);

    expect(outcome, RecapOutcome.skippedEmpty);
    expect(fake.callCount, 0);
    expect(await appState.getValue(chapterRecapKey(ch)), isNull);
  });

  test('非瞬时失败 ⇒ 不重试、不写摘要 key，只在 meta 留痕', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '正文');
    final fake = _FakeCompleter()
      ..failures.add(FormatException('模型返回不是合法 JSON'));

    final outcome = await wiringWith(fake).generateForChapter(ch);

    expect(outcome, RecapOutcome.failed);
    expect(fake.callCount, 1, reason: '解析失败重试只会重复同一结果');
    expect(await appState.getValue(chapterRecapKey(ch)), isNull);
    expect(
      await appState.getValue(chapterRecapMetaKey(ch)),
      contains('"failed"'),
    );
  });

  test('瞬时失败 ⇒ 重试 1 次后成功（总调用 2 次）', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '正文');
    final fake = _FakeCompleter(defaultText: '重试后梗概')
      ..failures.add(
        DioException(
          requestOptions: RequestOptions(path: '/chat'),
          type: DioExceptionType.connectionTimeout,
        ),
      );

    final outcome = await wiringWith(fake).generateForChapter(ch);

    expect(outcome, RecapOutcome.generated);
    expect(fake.callCount, 2, reason: '瞬时失败只许重试 1 次');
    expect((await wiringWith(fake).readRecap(ch))!.text, '重试后梗概');
  });

  test('前序摘要 ≤1200 字：更老的整章丢弃并记 prior_truncated_from', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final c1 = await chapters.createChapter(
      ms,
      title: '第一章',
      content: '甲' * 50,
    );
    final c2 = await chapters.createChapter(
      ms,
      title: '第二章',
      content: '乙' * 50,
    );
    final c3 = await chapters.createChapter(
      ms,
      title: '第三章',
      content: '丙' * 50,
    );
    final c4 = await chapters.createChapter(
      ms,
      title: '第四章',
      content: '丁' * 50,
    );

    // 每章梗概 500 字 ⇒ 三章累计 1502 字，必然超 1200
    final fake = _FakeCompleter(defaultText: '梗' * 500);
    for (final id in [c1, c2, c3]) {
      await wiringWith(fake).generateForChapter(id);
    }
    final beforeCalls = fake.callCount;
    final outcome = await wiringWith(fake).generateForChapter(c4);
    expect(outcome, RecapOutcome.generated);
    expect(fake.callCount - beforeCalls, 1);

    final prompt = _userPrompt(fake.calls.last);
    final priorSeg = prompt.split('【本章正文】').first;
    expect(
      priorSeg.length,
      lessThanOrEqualTo(kRecapPriorMaxChars + 40),
      reason: '前序摘要段不许超 1200 字（括号给标签余量）',
    );
    expect(priorSeg.length, lessThan(1502), reason: '必须真的丢掉了更老的整章');

    final meta = await appState.getValue(chapterRecapMetaKey(c4));
    expect(meta, contains('"prior_truncated_from"'));
    expect(meta, isNot(contains('"prior_truncated_from":null')));
  });

  test('不做 backfill：只给目标章写 key，别的章没有摘要', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final c1 = await chapters.createChapter(
      ms,
      title: '第一章',
      content: '甲' * 20,
    );
    final c2 = await chapters.createChapter(
      ms,
      title: '第二章',
      content: '乙' * 20,
    );
    final c3 = await chapters.createChapter(
      ms,
      title: '第三章',
      content: '丙' * 20,
    );
    final fake = _FakeCompleter();

    await wiringWith(fake).generateForChapter(c2);

    expect(fake.callCount, 1);
    expect(await appState.getValue(chapterRecapKey(c1)), isNull);
    expect(await appState.getValue(chapterRecapKey(c3)), isNull);
    expect(await appState.getValue(chapterRecapKey(c2)), isNotNull);
  });

  test('上一章摘要：读前一章；前章正文改了 ⇒ 灰态', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final c1 = await chapters.createChapter(
      ms,
      title: '第一章',
      content: '甲' * 20,
    );
    final c2 = await chapters.createChapter(
      ms,
      title: '第二章',
      content: '乙' * 20,
    );
    final fake = _FakeCompleter(defaultText: '第一章梗概');
    await wiringWith(fake).generateForChapter(c1);

    final view = await wiringWith(fake).readPreviousChapterRecap(c2);
    expect(view, isNotNull);
    expect(view!.chapterId, c1);
    expect(view.isStale, isFalse);

    await chapters.saveChapterContent(c1, '甲' * 30);
    expect(
      (await wiringWith(fake).readPreviousChapterRecap(c2))!.isStale,
      isTrue,
    );
  });

  test('坏 JSON ⇒ 当不存在（不抛、不修数据）', () async {
    final ms = await manuscripts.createManuscript(title: '稿件');
    final ch = await chapters.createChapter(ms, title: '第一章', content: '正文');
    await appState.setValue(chapterRecapKey(ch), '{not json');

    expect(await wiringWith(_FakeCompleter()).readRecap(ch), isNull);
  });
}
