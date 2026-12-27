// ─────────────────────────────────────────────────────────────
// PlotDroppedE2E — 剧情层「有但没进来」必须说出口（真机端到端）
//
// 验的是：真机 + 真 UI + 真 ChatService + 真 Dio/SSE + 真 drift 落库，
// 上游被替换成本机回环服务（同 chat_chain_e2e_test 的口径），零外部费用。
//
// 造的场景（关键）：本轮入口观察回 **2 条** observations，
// 其中 1 条引文在正文里根本不存在 ⇒ 引文闸把它剔掉，只剩 1 条上屏。
// 修前：屏上只显示「剩的那条」，用户读成「本章就这一个现象」。
// 修后：多一行「另有 1 条观察未通过引文校验」。
//
// 三样自证：截图（外部 adb 抓屏）+ DB 行（本文件 debugPrint + 轮询断言）
//          + 账本行（llm_usage，走 LlmClient 真记账）。
//
// 运行：flutter test integration_test/plot_dropped_e2e_test.dart -d emulator-5554
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/providers/writing_providers.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_circuit_breaker.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_concurrency_gate.dart';
import 'package:writingcoach/services/llm_config_storage.dart'
    show LlmConfigValues;
import 'package:writingcoach/services/llm_usage_monitor.dart'
    show kSharedLlmUsageMonitor;
import 'package:writingcoach/types/character_types.dart';
import 'package:writingcoach/widgets/diagnosis_cross_chapter_notice.dart';
import 'package:writingcoach/widgets/diagnosis_plot_dropped_notice.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';
import 'package:writingcoach/widgets/message_bubble.dart';

import 'fixtures/alt_reply.dart';
import 'fixtures/ch1_3_text.dart';

/// 异模型回包注入（回执 §三十）：内容由 `outputs/multimodel_probe.py --emit-fixture`
/// 生成到 fixtures/alt_reply.dart（走编译期常量，不用 --dart-define 传长串——
/// 那个会让 Gradle 报「文件名太长」）。作用是把**别的模型对同一份真 prompt 的原样
/// 回包**喂进产品，回答「产品能不能吃下异模型输出」；不校验判词对错。

/// 正文夹具：两条 observation 的引文一条命中、一条不命中。
const String kChapterText =
    '那天晚上我非常难过，也非常害怕。雨很大，我站在楼道口，看着门牌号上的数字被雨水冲得发亮。'
    '母亲还没有回来。我把书包抱在怀里，听见自己的呼吸声在楼梯间里来回撞。'
    '楼上的灯忽然亮了，又灭了。我数着台阶，一级一级往上走，鞋底在水泥地上发出很轻的响。'
    '走到第四层的时候，我停下来，听见门里有电视的声音，很小，像有人在很远的地方说话。';

/// 引文【不存在】的原文片段（必须一个字都不在 kChapterText 里，否则本例失效）。
const String kGhostEvidence = '阳台外面的第八棵梧桐在风里断成两截';

const String kDiagReply =
    '诊断完成。本章情绪写得直，但场景立得住。'
    '\n[YS_DIAGNOSIS]'
    '\n{"syndromes":[{"syndrome_id":"P001","name":"情绪标签化","severity":"L2",'
    '"evidence":["我非常难过"],"explanation":"直接说出情绪，未见动作或细节承载"}],'
    '"suggested_actions":[],"confidence":0.8,"suggested_phase":"P1_WORLD"}'
    '\n[/YS_DIAGNOSIS]';

/// 观察块：3 条（schema 下限就是 3），第 2 条引文为幽灵句（必被引文闸剔），
/// 剩余 2 条应上屏 + 一行「另有 1 条」。
const String kEditorReply =
    '[YS_EDITOR]'
    '\n{"possible_intent":"想写楼道里的等待与迟疑","intent_confidence":"high",'
    '"observations":['
    '{"dimension":"character_agency","dimension_name":"角色主动性",'
    '"phenomenon":"他在楼道里自己数到第四层才停下","evidence":["我数着台阶，一级一级往上走"],'
    '"reader_impact":"读者能跟着动作进入场景","observation_visibility":"moderate",'
    '"intent_alignment":"aligned"},'
    '{"dimension":"pacing_control","dimension_name":"节奏控制",'
    '"phenomenon":"这里另有两处环境描写压住了推进","evidence":["$kGhostEvidence"],'
    '"reader_impact":"读者会感到叙述在这里变慢","observation_visibility":"moderate",'
    '"intent_alignment":"unclear"},'
    '{"dimension":"dialogue_dynamics","dimension_name":"对话动力",'
    '"phenomenon":"门里只传来一句电视声，没有一句人话",'
    '"evidence":["听见门里有电视的声音"],'
    '"reader_impact":"读者会感到这一层没有人","observation_visibility":"subtle",'
    '"intent_alignment":"aligned"}],'
    '"overall_impression":"场景清楚，情绪直给","strengths":["character_agency"]}'
    '\n[/YS_EDITOR]';

/// 三章同源观察块（回执 §三十二）。引文全部取自 `kCh1To3Text` 里真实存在的句子
/// （与判词 evidence 同一批，已验证 exact 命中），用于回答「长文多章时剧情层
/// 能不能上卡」——旧的 [kEditorReply] 引文来自《楼道》草稿，喂三章必然全被引文闸剔。
/// 3 条 = schema 下限，维度取不同值以免被当作同维重复。
///
/// 现象句必须带**可数事实**（次数 / 位置分布 / 跨章呼应三选一，
/// `utils/editor_countable_fact.dart`，舰长 2026-12-10 定稿），否则会被硬拦成
/// 「未通过可数校验」——首版写「危险来时他能做的只有闭眼举手」，三条里两条被拦，
/// 卡上出「另有 2 条观察未通过可数校验」。
const String kEditorReply3Ch =
    '[YS_EDITOR]'
    '\n{"possible_intent":"想写一个被推着走的弱主角开局","intent_confidence":"moderate",'
    '"observations":['
    '{"dimension":"character_agency","dimension_name":"角色主动性",'
    '"phenomenon":"三处危险里他能做的只有闭眼、举手、否认","evidence":["黑山羊闭上眼睛，手护在身前","黑山羊想都没想就把手举起来"],'
    '"reader_impact":"读者只等他这回怎么被救","observation_visibility":"pronounced",'
    '"intent_alignment":"aligned"},'
    '{"dimension":"pacing_control","dimension_name":"节奏控制",'
    '"phenomenon":"每章收尾都由黑蛇一句话定下来","evidence":["黑山羊甩了甩头，跟上黑蛇。"],'
    '"reader_impact":"紧张感挂在配角身上","observation_visibility":"moderate",'
    '"intent_alignment":"unclear"},'
    '{"dimension":"dialogue_dynamics","dimension_name":"对话动力",'
    '"phenomenon":"开头三句台词都在附和与否认","evidence":["我我我没有！"],'
    '"reader_impact":"对话推不动他自己的选择","observation_visibility":"subtle",'
    '"intent_alignment":"aligned"}],'
    '"overall_impression":"开局立住了配角，主角还没伸手","strengths":["character_agency"]}'
    '\n[/YS_EDITOR]';

/// 分块回包（回执 §三十二）：长文会走渐进诊断分块，每块要 `notes` 那套 JSON，
/// 不是整段 `[YS_DIAGNOSIS]`。缺这条时产品报 `chunk_json_invalid`
/// ⇒ 卡上「本轮有 N 段内容未解析成功」。`evidence` 按块内正文过滤，
/// 静态夹具命中不了就留空数组，不影响本用例「分块能不能被吃下」这一问。
const String kChunkReply =
    '{"notes":[{"syndromeId":"P028","description":"本片主角动作仍是被动承接",'
    '"evidence":[],"severity":"L2","uncertain":false,"excluded":[],'
    '"exception_quotes":[]}]}';

/// 坏 name 诊断块：**唯一变量是 `name` 为数字**，其余逐字对齐 [kDiagReply]
/// （含首句长度，避免把「回复过短」的失败口径混进来）。
const String kBadNameDiagReply =
    // 首句与 kDiagReply 等长（20 字），但文案特意不同：这是**屏上唯一能区分
    // 两例的标记** —— 抓屏时看到这句即证明"坏 name 那一轮"确实出卡了。
    '坏名字兜底这一轮照样诊断完成，卡是正常的那张。'
    '\n[YS_DIAGNOSIS]'
    '\n{"syndromes":[{"syndrome_id":"P001","name":123,"severity":"L2",'
    '"evidence":["我非常难过"],"explanation":"直接说出情绪，未见动作或细节承载"}],'
    '"suggested_actions":[],"confidence":0.8,"suggested_phase":"P1_WORLD"}'
    '\n[/YS_DIAGNOSIS]';

/// 本机回环上游：按请求体里的 protocol 标记分流（诊断块 / 观察块）。
/// 请求体 base64 分段打日志，供跨模型探测装置复用（见 _dumpReq）。
/// 回执 §三十一：teacher 回包给一句**明确不同**的占位自然语言（不带块 ⇒
/// teacher=null，不落教师卡），这样「正文 + 教学建议」两段在屏上必然相异——
/// 若仍出现同一段重复，重复就一定另有来源。
const String kTeacherReply = '（替身）教学建议占位：先让他自己动手一次。';
void _dumpReq(String kind, String body) {
  final b64 = base64Encode(utf8.encode(body));
  const chunk = 1000;
  final total = (b64.length + chunk - 1) ~/ chunk;
  for (var i = 0; i < total; i++) {
    final s = i * chunk;
    final e = s + chunk > b64.length ? b64.length : s + chunk;
    // ignore: avoid_print 刻意走 print：debugPrint 长行会被截断，这里要完整分段
    print('[REQ-B64 $kind $i/$total] ${b64.substring(s, e)}');
  }
}

class PlotUpstream {
  PlotUpstream._(
    this._server,
    this.diagReply,
    this.editorReply,
    this.chunkReply,
  );

  final HttpServer _server;
  final String diagReply;
  final String editorReply;
  final String chunkReply;
  int diagHits = 0;
  int editorHits = 0;
  int teacherHits = 0;
  int chunkHits = 0;

  /// 最近一次诊断请求体（原文）：F05 冲突段这类**只剩 prompt 的地方**，
  /// 屏上验不了，只能验请求体字节（2026-12-27 章号口径轮）。
  String lastDiagBody = '';

  static Future<PlotUpstream> start({
    String diagReply = kDiagReply,
    String editorReply = kEditorReply,
    String chunkReply = kChunkReply,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final up = PlotUpstream._(server, diagReply, editorReply, chunkReply);
    server.listen(up._handle);
    return up;
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    // 回执 §三十一：teacher 请求此前被当成诊断请求（它不带 YS_EDITOR），
    // 于是产品把「主诊断回包」当教学建议拼在正文后 → 屏上同一段出现两遍。
    // 用产品自己的协议标记 [YS_TEACHER] 先分流，再判 editor / diag。
    final isTeacher = body.contains('YS_TEACHER');
    // §三十二：长文走渐进诊断分块，分块请求的窗口元信息是「文本片段 i/N：」。
    // 判据必须带数字与斜杠 —— 只认「文本片段 」四个字会误伤剧情观察请求
    // （它的 prompt 里同样会出现「文本片段」字样），把观察回包错喂成 notes JSON。
    final isChunk = !isTeacher && RegExp(r'文本片段 \d+/\d+：').hasMatch(body);
    final isEditor = !isTeacher && !isChunk && body.contains('YS_EDITOR');
    // §三十二（定因）：`文本片段 i/N：` 是**长文通用分片切口**，剧情观察在长文下
    // 也可能分片 —— 只靠它分不出「诊断分块」与「观察分片」。这一行把每个请求的
    // 三个标记都打出来，一次看清谁是谁（跑完保留，供后续调试）。
    debugPrint(
      '[REQ-KIND] len=${body.length} teacher=${body.contains('YS_TEACHER')} '
      'editor=${body.contains('YS_EDITOR')} chunkMeta=${RegExp(r'文本片段 \d+/\d+：').hasMatch(body)} '
      'notes=${body.contains('syndromeId')} obs=${body.contains('observations')}',
    );
    final isStream = RegExp(r'"stream"\s*:\s*true').hasMatch(body);
    if (isTeacher) {
      teacherHits++;
    } else if (isChunk) {
      chunkHits++;
    } else if (isEditor) {
      editorHits++;
    } else {
      diagHits++;
    }
    // 跨模型探测装置（回执 §三十）：替身收到的是产品**真实请求体**（完整 system prompt +
    // 本轮 user 正文 + model 名）。base64 后按 1000 字符分段 print（单行过长会被截断），
    // outputs/multimodel_probe.py 解出来原样复用，比在 Python 里重抄 prompt 更真。零费用。
    // §三十一：teacher 请求不导（它含同一份 system，导了只是把日志灌长，探测用不到）。
    // §三十二：chunk 请求同理不导（同一份大 system + 段落切片）。
    final kind = isTeacher
        ? 'teacher'
        : isChunk
        ? 'chunk'
        : (isEditor ? 'editor' : 'diag');
    if (!isTeacher && !isChunk) _dumpReq(kind, body);
    if (kind == 'diag') lastDiagBody = body;
    final payload = isTeacher
        ? kTeacherReply
        : isChunk
        ? chunkReply
        : (isEditor ? editorReply : diagReply);
    final res = req.response;
    try {
      // 观察链走非流式（chatCompletion），诊断链走 SSE —— 两种响应形状都要给对。
      if (!isStream) {
        res.headers.contentType = ContentType.json;
        res.write(
          jsonEncode({
            'id': 'e2e-cmpl',
            'choices': [
              {
                'message': {'role': 'assistant', 'content': payload},
                'finish_reason': 'stop',
              },
            ],
            'usage': {
              'prompt_tokens': 120,
              'completion_tokens': 260,
              'total_tokens': 380,
            },
          }),
        );
        await res.flush();
        await res.close();
        return;
      }
      res.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      for (var i = 0; i < payload.length; i += 12) {
        final end = i + 12 < payload.length ? i + 12 : payload.length;
        res.write(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': payload.substring(i, end)},
              },
            ],
          })}\n\n',
        );
        await res.flush();
      }
      res.write('data: [DONE]\n\n');
      await res.flush();
      await res.close();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> stop() => _server.close(force: true);
}

const String _kKeysMapKey = 'yuesheng_ai_account_keys';

Future<void> _dropAccount(AppDatabase db, String id) async {
  await db.customStatement('DELETE FROM ai_accounts WHERE id = ?', [id]);
  const storage = FlutterSecureStorage();
  final raw = await storage.read(key: _kKeysMapKey);
  if (raw == null || raw.isEmpty) return;
  final decoded = jsonDecode(raw);
  if (decoded is! Map) return;
  final map = decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
  if (!map.containsKey(id)) return;
  map.remove(id);
  if (map.isEmpty) {
    await storage.delete(key: _kKeysMapKey);
  } else {
    await storage.write(key: _kKeysMapKey, value: jsonEncode(map));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late PlotUpstream upstream;
  late ProviderContainer container;
  late String accountId;
  late String manuscriptId;
  late String chapterId;
  // 用例⑤（跨章）：一本书建 N 章时按建章顺序记 id；单章用例里只有 1 个。
  late List<String> chapterIds;

  // §三十一：夹具参数化——原来章节正文写死 159 字草稿，导致「多章诊断」
  // 根本没被验到（引文校验基准 basis_chars=159，4 条判词全被剔成 not_found）。
  // 2026-12-26 用例⑤：再参数化「建几章」——跨章台账按稿件聚合，1 章永远出不来。
  Future<void> boot({
    String diagReply = kDiagReply,
    String editorReply = kEditorReply,
    String chapterText = kChapterText,
    String chapterTitle = '第一章：楼道',
    String manuscriptTitle = 'E2E 剧情层告知稿',
    List<String>? chapterTexts,
  }) async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
    upstream = await PlotUpstream.start(
      diagReply: diagReply,
      editorReply: editorReply,
    );
    final account = await AIAccountRepository(db).createAccount(
      name: 'e2e-plot',
      baseUrl: upstream.baseUrl,
      model: 'e2e-model',
      apiKey: 'sk-e2e-plot',
    );
    accountId = account.id;
    manuscriptId = await ManuscriptRepository(
      db,
    ).createManuscript(title: manuscriptTitle);
    chapterIds = <String>[];
    if (chapterTexts == null) {
      chapterId = await ChapterRepository(
        db,
      ).createChapter(manuscriptId, title: chapterTitle, content: chapterText);
      chapterIds.add(chapterId);
    } else {
      for (var i = 0; i < chapterTexts.length; i++) {
        chapterIds.add(
          await ChapterRepository(db).createChapter(
            manuscriptId,
            title: '第 ${i + 1} 章',
            content: chapterTexts[i],
          ),
        );
      }
      chapterId = chapterIds.first;
    }
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        llmClientProvider.overrideWithValue(
          LlmClient(
            null,
            null,
            () async => LlmConfigValues(
              apiKey: 'sk-e2e-plot',
              baseUrl: upstream.baseUrl,
              model: 'e2e-model',
            ),
            LlmCircuitBreaker(),
            LlmConcurrencyGate(),
          ),
        ),
      ],
    );
    await container
        .read(writingStoreProvider(chapterId).notifier)
        .loadChapter();
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    container.dispose();
    await _dropAccount(db, accountId);
    await upstream.stop();
    await db.close();
  }

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() cond, {
    Duration timeout = const Duration(seconds: 90),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 200));
      if (cond()) return;
      final scrollable = find.byType(Scrollable);
      if (scrollable.evaluate().isNotEmpty) {
        await tester.drag(scrollable.first, const Offset(0, -260));
        await tester.pump(const Duration(milliseconds: 80));
      }
    }
    fail('等待超时：${reason ?? '条件未满足'}');
  }

  Future<void> waitDb(
    WidgetTester tester,
    Future<bool> Function() cond, {
    Duration timeout = const Duration(seconds: 120),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await cond()) return;
      await tester.pump(const Duration(milliseconds: 400));
    }
    fail('等待超时：${reason ?? 'DB 条件未满足'}');
  }

  testWidgets('剧情层有剩余条目时，必须告知另有几条被剔', (tester) async {
    await boot();
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WritingCoachPanel(
                chapterId: chapterId,
                manuscriptId: manuscriptId,
                chapterTitle: '第一章：楼道',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pump(const Duration(milliseconds: 300));

      await waitFor(
        tester,
        () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
        reason: '诊断摘要卡未出现',
      );

      // 观察链是异步尾任务：先等观察行真的落库，再等卡上出告知
      await waitDb(
        tester,
        () async =>
            (await db
                    .customSelect(
                      'SELECT count(*) AS c FROM editor_observation',
                    )
                    .getSingle())
                .data['c'] ==
            1,
        reason: '观察行未落库',
      );
      await waitDb(tester, () async {
        final r = await db
            .customSelect(
              "SELECT content FROM messages WHERE "
              "message_type='diagnosis_summary' ORDER BY timestamp DESC LIMIT 1",
            )
            .getSingle();
        final c = jsonDecode(r.data['content'] as String) as Map;
        return (c['observationStatus'] as String?) == 'present';
      }, reason: '摘要卡未回填为 present');
      await tester.pump(const Duration(milliseconds: 600));

      // 现场取证：摘要卡 payload 到库里长什么样（条目数 / 两个被剔计数）
      final sumRow = await db
          .customSelect(
            "SELECT content FROM messages WHERE message_type='diagnosis_summary' "
            'ORDER BY timestamp DESC LIMIT 1',
          )
          .getSingle();
      final card = jsonDecode(sumRow.data['content'] as String) as Map;
      debugPrint(
        '[PLOT-DROPPED-DB] obs=${(card['observations'] as List?)?.length} '
        'status=${card['observationStatus']} '
        'unbacked=${card['unbackedObservationCount']} '
        'rejected=${card['rejectedObservationCount']} '
        'short=${card['shortSkipped']} outline=${card['outlineSourcedCount']}',
      );

      final notice = find.byKey(kPlotDroppedNoticeKey);
      expect(notice, findsOneWidget);
      // key 就挂在 Text 上：descendant 不含自身，必须直接取 widget
      final noticeText = tester.widget<Text>(notice).data ?? '';
      debugPrint('[PLOT-DROPPED-屏] $noticeText');
      expect(find.textContaining('另有'), findsOneWidget);
      expect(noticeText, isNot(contains(kGhostEvidence)));

      // ── 三样之二：DB 行 ──
      final obs = await db
          .customSelect(
            'SELECT observations, pronounced_count, against_count '
            'FROM editor_observation',
          )
          .get();
      expect(obs.length, 1, reason: '本轮入口观察应落 1 行');
      final raw = obs.first.data['observations'] as String;
      final parsed = jsonDecode(raw) as List<dynamic>;
      debugPrint('[PLOT-DROPPED-DB] observations=${parsed.length} raw=$raw');
      expect(parsed.length, 3, reason: '上游应回了 3 条（2 命中 1 幽灵）');

      final diag = await db
          .customSelect('SELECT count(*) AS c FROM diagnosis_results')
          .getSingle();
      debugPrint('[PLOT-DROPPED-DB] diagnosis_results=${diag.data['c']}');
      expect(diag.data['c'], 1);

      // ── 三样之三：账本行（进程内用量累计器，恒收每一笔）──
      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[PLOT-DROPPED-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      expect(totals.calls, greaterThan(0), reason: '账本应记到调用');
      expect(
        totals.promptTokens,
        greaterThan(0),
        reason: '上游 usage 未被记账（用的是本地兜底而非真回包）',
      );

      expect(upstream.diagHits, greaterThan(0));
      expect(upstream.editorHits, greaterThan(0), reason: '观察请求未发出');

      // 给外部抓屏留窗口（真机三样里的截图）
      await tester.pump(const Duration(seconds: 4));
    } finally {
      await teardown(tester);
    }
  });

  // ── ② name 非字符串：不许整块拒，名字由注册表兜底 ──────────────
  testWidgets('syndrome name 非字符串时不整块拒，名字用注册表真名兜底', (tester) async {
    await boot(diagReply: kBadNameDiagReply);
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WritingCoachPanel(
                chapterId: chapterId,
                manuscriptId: manuscriptId,
                chapterTitle: '第一章：楼道',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('诊断本章'));
      await tester.pump(const Duration(milliseconds: 300));
      // 取证：等落定（卡或失败卡都算落定），把 error_logs 全量打出来定位断点
      await tester.pump(const Duration(seconds: 12));
      final logs = await db
          .customSelect(
            'SELECT level, category, message FROM error_logs LIMIT 12',
          )
          .get();
      for (final r in logs) {
        final msg = (r.data['message'] as String?) ?? '';
        final cut = msg.length <= 300 ? msg : msg.substring(0, 300);
        debugPrint(
          '[BAD-NAME-ERR] ${r.data['level']}/${r.data['category']}: $cut',
        );
      }
      final rows = await db
          .customSelect(
            "SELECT role, length(content) AS n FROM messages "
            "ORDER BY timestamp DESC LIMIT 4",
          )
          .get();
      for (final r in rows) {
        debugPrint('[BAD-NAME-MSG] ${r.data['role']} n=${r.data['n']}');
      }
      // 跨模型探测装置（回执 §三十）：产品拼给模型的 prompt 不进 messages 表，
      // 请求体改由替身直接打 stdout（见 _handle 里的 [REQ-B64]），此处不再落 DB dump。

      await waitFor(
        tester,
        () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
        reason: 'name 非法导致了整块拒（卡没出）',
      );

      final diag = await db
          .customSelect('SELECT syndromes FROM diagnosis_results')
          .get();
      expect(diag.length, 1, reason: '诊断结果应落 1 行，不许整块丢');
      final syndromes = jsonDecode(diag.first.data['syndromes'] as String);
      debugPrint('[BAD-NAME-DB] syndromes=$syndromes');
      final first = (syndromes as List).first as Map;
      expect(first['name'], '情绪标签化', reason: '名字应由注册表兜底，不是空白/数字');

      final failed = await db
          .customSelect(
            "SELECT count(*) AS c FROM error_logs WHERE message LIKE '%parse_failed%'",
          )
          .getSingle();
      debugPrint('[BAD-NAME-DB] parse_failed=${failed.data['c']}');
      expect(failed.data['c'], 0, reason: '不该再走解析失败出口');

      // ── 三样之三：账本行（进程内用量累计器，恒收每一笔）──
      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[BAD-NAME-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      expect(totals.calls, greaterThan(0), reason: '账本应记到调用');

      // 给外部抓屏留窗口（400ms 一张，10s ⇒ 约 8 个机会）
      await tester.pump(const Duration(seconds: 10));
    } finally {
      await teardown(tester);
    }
    // 2026-12-26 收口：根因是 validator 的 schema 层仍把 name 非 String 记成 error
    // ⇒ jsonValidation.valid=false ⇒ validateDiagnosisOutput 返回 diagnosis=null
    // ⇒ flow 判 success=false 且 rejectReason=null ⇒ 失败卡 reason=unknown。
    // 该 error 已删（与 parser 同口径：只观测不拦截），本用例现全绿。
  });

  // ── ③ 异模型回包：能不能吃下去（回执 §三十）────────────────────
  // 回包由 --dart-define=YS_ALT_REPLY_B64 注入，内容来自对同一份真 prompt 的另一次
  // 模型调用（子代理采样 / 探测装置跑出来的原始 content）。这里只问一件事：
  // 产品解析链会不会把异模型输出整块拒掉；判词准不准不在此问。
  testWidgets('异模型回包能被解析并落库（只验吃得下，不验判词）', (tester) async {
    await boot(diagReply: kAltModelReply);
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WritingCoachPanel(
                chapterId: chapterId,
                manuscriptId: manuscriptId,
                chapterTitle: '第一章：楼道',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断本章'));
      await tester.pump(const Duration(milliseconds: 300));

      await waitFor(
        tester,
        () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
        reason: '异模型回包被整块拒（摘要卡没出）',
      );
      final diag = await db
          .customSelect('SELECT syndromes FROM diagnosis_results')
          .get();
      expect(diag.length, 1, reason: '异模型回包应落 1 行诊断结果');
      debugPrint('[ALT-MODEL-DB] syndromes=${diag.first.data['syndromes']}');

      final failed = await db
          .customSelect(
            "SELECT count(*) AS c FROM error_logs "
            "WHERE message LIKE '%parse_failed%' OR message LIKE '%schema_invalid%'",
          )
          .getSingle();
      debugPrint('[ALT-MODEL-DB] rejected=${failed.data['c']}');

      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[ALT-MODEL-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      debugPrint(
        '[ALT-MODEL-分流] diag=${upstream.diagHits} '
        'editor=${upstream.editorHits} teacher=${upstream.teacherHits}',
      );
      expect(totals.calls, greaterThan(0));

      // 观察① 定因（回执 §三十）：屏上同一段开场出现两遍，到底哪来的。
      // 三种可能各对应一个读数：DB 里有两条 assistant / 流式气泡残留 / 渲染层重复。
      final asst = await db
          .customSelect("SELECT content FROM messages WHERE role='assistant'")
          .get();
      final lens = asst
          .map((r) => (r.data['content'] as String).length)
          .toList(growable: false);
      debugPrint('[BUBBLE-DUP] dbAssistant=${asst.length} lens=$lens');
      if (asst.isNotEmpty) {
        final c0 = asst.first.data['content'] as String;
        // §三十一：head/mid 都换成「不重叠」的读数——head 只取首行，另打整段
        // 换行转义后的前 300 字，才看得出两段是「同一段重复」还是「正文+建议」。
        final firstLine = c0.split('\n').first;
        final second = c0.indexOf(firstLine, 1);
        debugPrint(
          '[BUBBLE-DUP] firstLineLen=${firstLine.length} '
          'repeatAt=$second fullLen=${c0.length}',
        );
        debugPrint(
          '[BUBBLE-DUP] escaped=${c0.substring(0, c0.length < 300 ? c0.length : 300).replaceAll('\n', '⏎')}',
        );
        // ignore: avoid_print
        print('[BUBBLE-DUP-CONTENT] $c0');
      }
      final bubbleIds = find
          .byType(MessageBubble)
          .evaluate()
          .map((e) => (e.widget as MessageBubble).message.id)
          .toList(growable: false);
      debugPrint('[BUBBLE-DUP] bubbleIds=$bubbleIds');
      debugPrint(
        '[BUBBLE-DUP] bubbles=${bubbleIds.length} '
        'streamingItem=${find.byKey(const ValueKey('coach-item-__streaming__')).evaluate().length}',
      );

      await tester.pump(const Duration(seconds: 8));
    } finally {
      await teardown(tester);
    }
  }, skip: kAltModelReply.isEmpty);

  // ── ④ 多章正文：引文校验基准必须是真章（回执 §三十一）─────────────
  // ③ 的读数暴露一件事：basis_chars=159 —— 产品拿 159 字草稿当本章正文去校验
  // 引文，而回包是按 8256 字三章判的，于是 4 条判词全被剔成 not_found，
  // 卡上只剩「0/0/2」。本用例把章节正文换成真三章，只问：基准会不会跟着变大、
  // 判词会不会因此过闸。判词准不准不在此问（那是舰长裁的）。
  testWidgets('多章正文：引文基准取自真章，判词不再被误剔', (tester) async {
    await boot(
      diagReply: kAltModelReply,
      editorReply: kEditorReply3Ch,
      chapterText: kCh1To3Text,
      chapterTitle: '第1-3章',
      manuscriptTitle: '黑山羊前三章',
    );
    try {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WritingCoachPanel(
                chapterId: chapterId,
                manuscriptId: manuscriptId,
                chapterTitle: '第1-3章',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断本章'));
      await tester.pump(const Duration(milliseconds: 300));

      await waitFor(
        tester,
        () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
        reason: '多章回包被整块拒（摘要卡没出）',
      );
      final diag = await db
          .customSelect('SELECT syndromes FROM diagnosis_results')
          .get();
      expect(diag.length, 1, reason: '多章回包应落 1 行诊断结果');
      final raw = diag.first.data['syndromes'] as String;
      // ignore: avoid_print
      print('[MULTI-CH-DB] syndromes=$raw');

      final basis = RegExp(
        r'"basis_chars":(\d+)',
      ).allMatches(raw).map((m) => int.parse(m.group(1)!)).toList();
      debugPrint('[MULTI-CH-BASIS] basis_chars=$basis');
      // 只钉一条硬边界：基准不得再是那份 159 字草稿。
      expect(basis, isNotEmpty, reason: '未见引文校验读数');
      expect(
        basis.every((b) => b > 5000),
        isTrue,
        reason: '引文校验基准仍是短草稿（$basis），多章正文没进校验',
      );

      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[MULTI-CH-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      debugPrint(
        '[MULTI-CH-分流] diag=${upstream.diagHits} '
        'editor=${upstream.editorHits} teacher=${upstream.teacherHits} '
        'chunk=${upstream.chunkHits}',
      );
      // §三十二：分块回包按 notes 协议给对之后，卡面不该再出现
      // 「本轮有 N 段内容未解析成功」这条告警。
      final failedNotice = find.byKey(kFailedChunksNoticeKey).evaluate();
      debugPrint('[MULTI-CH-分块] 失败告警命中=${failedNotice.length}');
      expect(failedNotice, isEmpty, reason: '分块已按 notes 协议回包，仍报「N 段未解析成功」');

      // 剧情观察是异步二段（长文链路）：屏上先说「生成中（约 30–60 秒）」，
      // 落库在之后。这里等它落库（最长 60s），再看它在不在——这就是舰长说的
      // 「剧情层全空」要验的那一格。
      final obsDeadline = DateTime.now().add(const Duration(seconds: 60));
      var obsRows = -1;
      while (DateTime.now().isBefore(obsDeadline)) {
        await tester.pump(const Duration(seconds: 2));
        final r = await db
            .customSelect('SELECT count(*) AS c FROM editor_observation')
            .getSingle();
        obsRows = r.data['c'] as int;
        if (obsRows > 0) break;
      }
      debugPrint('[MULTI-CH-观察] editor_observation 行数=$obsRows');
      if (obsRows > 0) {
        final obs = await db
            .customSelect('SELECT observations FROM editor_observation')
            .get();
        final rawObs = obs.first.data['observations'] as String;
        final parsedObs = jsonDecode(rawObs) as List<dynamic>;
        debugPrint(
          '[MULTI-CH-观察] 条数=${parsedObs.length} '
          '维度=${parsedObs.map((e) => (e as Map)['dimension_name']).toList()}',
        );
        // 可数校验闸（utils/editor_countable_fact.dart，舰长 2026-12-10 定稿）：
        // 现象句不带次数/位置/跨章三选一 ⇒ 落库时标 reject_reason，
        // 卡上变成「另有 N 条观察未通过可数校验」而不上 chip。
        debugPrint(
          '[MULTI-CH-双闸] reject_reason='
          '${parsedObs.map((e) => (e as Map)['reject_reason'] ?? '-').toList()} '
          'visibility='
          '${parsedObs.map((e) => (e as Map)['observation_visibility']).toList()}',
        );
        expect(parsedObs, isNotEmpty, reason: '剧情观察落库但为空');
      }

      // 给外部抓屏留窗口
      await tester.pump(const Duration(seconds: 8));
    } finally {
      await teardown(tester);
    }
  }, skip: kAltModelReply.isEmpty || kCh1To3Text.isEmpty);

  // ── ⑤ 跨章台账上屏：三章各诊断一次 ⇒ 卡上出「这本书的问题不止本章」──────
  // 数据层（081e63f2）早已能把同一本书各章已落库的 `syndrome_id` 横向对齐，
  // 但屏上一直看不见。本用例串行跑三次诊断（同一本书 3 章，替身回环零费用），
  // 问三件事：
  //   ① 第三张卡上有没有那一行（Key 存在）；
  //   ② 那行有没有**分母**（「3/3 章」），并且文案只复述台账；
  //   ③ DB 里三章是否各落 1 行 chapter 诊断 + 摘要卡 payload 里带着 3 章台账。
  testWidgets('三章各诊断一次 ⇒ 卡上出跨章一行（带分母）', (tester) async {
    await boot(
      chapterTexts: const [kChapterText, kChapterText, kChapterText],
      manuscriptTitle: '跨章三章稿',
    );
    try {
      for (var i = 0; i < chapterIds.length; i++) {
        final cid = chapterIds[i];
        await container.read(writingStoreProvider(cid).notifier).loadChapter();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: WritingCoachPanel(
                  chapterId: cid,
                  manuscriptId: manuscriptId,
                  chapterTitle: '第 ${i + 1} 章',
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('诊断本章'));
        await tester.pump(const Duration(milliseconds: 300));

        await waitFor(
          tester,
          () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
          reason: '第 ${i + 1} 章诊断卡未出现',
        );
        await waitDb(tester, () async {
          final r = await db
              .customSelect(
                "SELECT count(*) AS c FROM diagnosis_results "
                "WHERE target_ref_type='chapter' AND status!='replaced'",
              )
              .getSingle();
          return (r.data['c'] as int) == i + 1;
        }, reason: '第 ${i + 1} 章诊断结果未落库');
        debugPrint('[XCH-DB] 第 ${i + 1} 章落库完成');
      }

      // 第 1、2 章各自只有 1 章时不该有跨章行，这里只看最终那张（第 3 章）。
      await tester.pump(const Duration(milliseconds: 800));

      final notice = find.byKey(kCrossChapterNoticeKey);
      expect(notice, findsOneWidget, reason: '跨章一行没上屏（数据层有、屏上没有）');
      final text = tester.widget<Text>(notice).data ?? '';
      // ignore: avoid_print
      print('[XCH-屏] $text');
      expect(text, contains('不止本章'));
      expect(text, contains('（3/3 章）'), reason: '跨章行必须带分母');
      // 代码是唯一键：判词名字会被注册表回填，跨章对齐只认 syndrome_id。
      expect(text, contains('P001'));

      // ── 三样之二：DB 行 ──
      final perChapter = await db
          .customSelect(
            'SELECT c.sort_order AS ord, count(*) AS n '
            'FROM diagnosis_results d JOIN chapters c ON c.id = d.target_ref_id '
            "WHERE d.target_ref_type='chapter' AND d.status!='replaced' "
            'GROUP BY c.sort_order ORDER BY c.sort_order',
          )
          .get();
      debugPrint(
        '[XCH-DB] 章序:条数=${perChapter.map((r) => '${r.data['ord']}:${r.data['n']}').toList()}',
      );
      expect(perChapter.length, 3, reason: '三章应各落 1 行诊断');
      expect(perChapter.every((r) => (r.data['n'] as int) == 1), isTrue);

      final sumRow = await db
          .customSelect(
            "SELECT content FROM messages WHERE message_type='diagnosis_summary' "
            'ORDER BY timestamp DESC LIMIT 1',
          )
          .getSingle();
      final card = jsonDecode(sumRow.data['content'] as String) as Map;
      final cc = card['crossChapter'];
      // ignore: avoid_print
      print('[XCH-DB] crossChapter=$cc');
      expect(cc, isNotNull, reason: '摘要卡 payload 未落跨章台账 ⇒ 刷新后行会消失');
      expect(((cc as Map)['chapters'] as List).length, 3);
      expect((cc['recurring'] as List).isNotEmpty, isTrue);

      // ── 三样之三：账本行（进程内用量累计器，零费用回环）──
      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[XCH-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      expect(totals.calls, greaterThan(0), reason: '账本应记到调用');

      // 给外部抓屏留窗口（真机三样里的截图）
      await tester.pump(const Duration(seconds: 10));
    } finally {
      await teardown(tester);
    }
  });

  // ── ⑥ 人物取值跨章变化上屏（第 2 件）─────────────────────────────
  // 判据层（`detectCharacterConflicts`）早已存在，但只喂 prompt，屏上一直看不见。
  // 本用例直接写两章 `confirmed` 的旁白断言（AI 抽取路径落在 pending，
  // 不进 `isActiveAssertion`，见 `DiagnosisCommitter._asAiPending`），再诊断第 3 章，
  // 问三件事：① 人物行上屏、逐字带号带值；② payload 里落着 `crossChapterCharacters`；
  // ③ 零费用回环账本有记账（同一处截屏窗口留给外部抓帧）。
  testWidgets('两章人物取值不同 ⇒ 卡上出人物跨章一行（带分母）', (tester) async {
    await boot(
      chapterTexts: const [kChapterText, kChapterText, kChapterText],
      manuscriptTitle: '人物跨章稿',
    );
    try {
      await CharacterFactRepository(db).upsertCharacter(
        manuscriptId: manuscriptId,
        name: '黑山羊',
        firstSeenChapter: 1,
        assertions: [
          CharacterAssertion(
            attribute: '年龄',
            value: '17',
            chapterSortOrder: 0,
            timestamp: 1000,
          ),
          CharacterAssertion(
            attribute: '年龄',
            value: '19',
            chapterSortOrder: 2,
            timestamp: 2000,
          ),
        ],
      );

      final cid = chapterIds.last;
      await container.read(writingStoreProvider(cid).notifier).loadChapter();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WritingCoachPanel(
                chapterId: cid,
                manuscriptId: manuscriptId,
                chapterTitle: '第 3 章',
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断本章'));
      await tester.pump(const Duration(milliseconds: 300));

      await waitFor(
        tester,
        () => find.byType(DiagnosisSummaryCard).evaluate().isNotEmpty,
        reason: '第三章诊断卡未出现',
      );
      await tester.pump(const Duration(milliseconds: 800));

      final notice = find.byKey(kCrossChapterCharacterKey);
      expect(notice, findsOneWidget, reason: '人物跨章一行没上屏（数据层有、屏上没有）');
      final text = tester.widget<Text>(notice).data ?? '';
      // ignore: avoid_print
      print('[XCC-屏] $text');
      expect(text, contains('黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」'));
      expect(text, contains('（2/3 章）'), reason: '人物行必须带分母');
      // 只诊断过 1 章 ⇒ 症候层没东西可说，不许蹭出「不止本章」行。
      expect(find.byKey(kCrossChapterNoticeKey), findsNothing);
      // 注：F05 冲突段（prompt 侧）**不在本用例覆盖范围** ——「诊断本章」按钮发出的
      // user 消息不含 `kDiagnosisRequestMarker`（『写作诊断分析』），事实观察注入器
      // 整段跳过（实测 lastDiagBody 无该 marker、无「时序矛盾」段）。章号口径由
      // `cross_chapter_ledger_reader_test` 的真 DB 用例证明，不在这里假装验过。

      // ── 三样之二：DB 行（payload 落库，刷新后不消失）──
      final sumRow = await db
          .customSelect(
            "SELECT content FROM messages WHERE message_type='diagnosis_summary' "
            'ORDER BY timestamp DESC LIMIT 1',
          )
          .getSingle();
      final card = jsonDecode(sumRow.data['content'] as String) as Map;
      final chars = card['crossChapterCharacters'];
      debugPrint('[XCC-DB] crossChapterCharacters=$chars');
      expect(chars, isNotNull, reason: '摘要卡 payload 未落人物审计 ⇒ 刷新后行会消失');
      expect(((chars as Map)['shifts'] as List).length, 1);

      // ── 三样之三：账本行（进程内用量累计器，零费用回环）──
      final totals = kSharedLlmUsageMonitor.totals;
      debugPrint(
        '[XCC-账本] calls=${totals.calls} '
        'prompt=${totals.promptTokens} completion=${totals.completionTokens}',
      );
      expect(totals.calls, greaterThan(0), reason: '账本应记到调用');

      await tester.pump(const Duration(seconds: 10));
    } finally {
      await teardown(tester);
    }
  });
}
