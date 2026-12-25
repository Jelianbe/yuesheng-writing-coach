// ─────────────────────────────────────────────────────────────
// ChatChainE2E — 真机「对话链路」端到端用例（设备上跑，零外部成本）
//
// 目的：把此前只靠手动 adb 注入 + uiautomator 观察验证的对话链路，
//       固化成可复跑的设备端用例；验的是**真机 + 真 UI + 真 ChatService +
//       真 Dio/SSE 解析 + 真 drift 落库**这一段，只有上游模型被替换成本机
//       回环 HTTP 服务（可控四种形态）。
//
// 为什么上游要替身：真上游每次跑都要花钱、且无法稳定复现「空流 / 坏帧」。
//       所以「上游是替身」是唯一被替换的一环，其余全部是产品真实代码路径。
//       要真上游另见 integration_test/coach_polish_real_network_test.dart。
//
// 覆盖（4 例）：
//   ① 对话：输入 → 发送 → assistant 气泡出现 + messages 两行 + truncated=0
//   ② 诊断成功：点「诊断本章」→ 诊断摘要卡出现 + diagnosis_results 落 1 行
//   ③ 诊断空流：上游零 token → 失败卡出现 + error_logs reason=empty_stream
//      + diagnosis_results 不增（不许拿空流当成功）
//   ④ 诊断坏帧：上游回非法帧 → 失败卡 + reason=sse_bad_json
//      + 建议文案不得是 legacy「上传一段你最近写的文章」（已给正文还劝补内容 = 错误归因）
//
// 运行（设备须在线）：
//   flutter test integration_test/chat_chain_e2e_test.dart -d emulator-5554
// 成本：0（上游是本机回环服务，不碰 outputs/llm_usage.jsonl 那两本账）
// 与门禁关系：不入门禁（门禁只跑 test/，integration_test 只做格式与静态分析）。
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
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/features/chat/chat_page.dart';
import 'package:writingcoach/features/writing/writing_coach_panel.dart';
import 'package:writingcoach/providers/app_providers.dart';
import 'package:writingcoach/providers/session_providers.dart';
import 'package:writingcoach/providers/writing_providers.dart';
import 'package:writingcoach/services/llm_circuit_breaker.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_concurrency_gate.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_config_storage.dart'
    show LlmConfigValues;
import 'package:writingcoach/widgets/diagnosis_failed_card.dart';
import 'package:writingcoach/widgets/diagnosis_summary/diagnosis_summary_card.dart';

// ── 上游替身 ────────────────────────────────────────────────

/// 上游四种形态
enum UpstreamMode {
  /// 正常流：先吐出 [reply] 的全部字符，再 [DONE]
  ok,

  /// 空流：200 + 空 body（零 token ⇒ 产品应走空流失败出口）
  emptyStream,

  /// 坏帧：有帧但 JSON 非法（⇒ 产品应落 sse_bad_json）
  badJson,

  /// 断流：正常吐几帧后直接关连接、不发 `data: [DONE]`
  /// （⇒ 产品应判「回复中断」并 mark truncated，不许当正常收尾）
  truncate,
}

/// 本机回环上游：替代真实模型端点，行为可控、可复现、零费用。
class LoopbackUpstream {
  LoopbackUpstream._(this._server, this.mode, this.reply);

  final HttpServer _server;
  final UpstreamMode mode;
  final String reply;

  /// 收到过的请求数（用于断言「产品确实发了请求」，也便于排查零调用）
  int hits = 0;

  static Future<LoopbackUpstream> start(
    UpstreamMode mode, {
    String reply = '这是端到端夹具回复。',
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final up = LoopbackUpstream._(server, mode, reply);
    server.listen(up._handle);
    return up;
  }

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest req) async {
    hits++;
    await utf8.decoder.bind(req).join(); // 读空请求体，避免连接挂住
    final res = req.response;
    res.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    try {
      switch (mode) {
        case UpstreamMode.ok:
          // 帧格式对齐 llm_client 的解析口径：data: {"choices":[{"delta":{"content":…}}]}
          for (var i = 0; i < reply.length; i += 12) {
            final end = i + 12 < reply.length ? i + 12 : reply.length;
            final chunk = jsonEncode({
              'choices': [
                {
                  'delta': {'content': reply.substring(i, end)},
                },
              ],
            });
            res.write('data: $chunk\n\n');
            await res.flush();
          }
          res.write('data: [DONE]\n\n');
          break;
        case UpstreamMode.emptyStream:
          // 什么都不写：200 但零帧、零 token
          break;
        case UpstreamMode.badJson:
          // 两帧都非法：解析抛错 → 计坏帧、出零 token
          res.write('data: {"choices":[{"delta":\n\n');
          res.write('data: 这里不是 JSON\n\n');
          break;
        case UpstreamMode.truncate:
          // 只发前半段，且**不发** [DONE] —— 模拟对端中途断流
          final half = reply.substring(0, (reply.length / 2).ceil());
          res.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': half},
                },
              ],
            })}\n\n',
          );
          await res.flush();
          // 不发 `data: [DONE]`，直接结束响应 = 对端主动关流
          await res.close();
          return;
      }
      await res.flush();
      await res.close();
    } catch (_) {
      // 客户端提前断开属正常（产品侧超时/重试），不吞测试
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> stop() => _server.close(force: true);
}

// ── 诊断块夹具（合法 YS_DIAGNOSIS；L1 严重度 ⇒ 不触发 Teacher 二次调用）──

const String kDiagReply =
    '诊断完成。本章情绪写得直，但场景立得住。'
    '\n[YS_DIAGNOSIS]'
    '\n{"syndromes":[{"syndrome_id":"s1","name":"情绪直陈","severity":"L1",'
    '"evidence":["我非常难过"],"explanation":"直接说出情绪，未见动作或细节承载"}],'
    '"suggested_actions":[],"confidence":0.8,"suggested_phase":"P1_WORLD"}'
    '\n[/YS_DIAGNOSIS]';

const String kLongContent =
    '那天晚上我非常难过，也非常害怕。雨很大，我站在楼道口，看着门牌号上的数字被雨水冲得发亮。'
    '母亲还没有回来。我把书包抱在怀里，听见自己的呼吸声在楼梯间里来回撞。'
    '楼上的灯忽然亮了，又灭了。我数着台阶，一级一级往上走，鞋底在水泥地上发出很轻的响。'
    '走到第四层的时候，我停下来，听见门里有电视的声音，很小，像有人在很远的地方说话。';

/// secure storage 里的账号 key map 键（与 AIAccountRepository._kKeysMapKey 同值；
/// 对方是私有常量，这里按值引用并注明来源，改动时两边一起改）
const String _kKeysMapKey = 'yuesheng_ai_account_keys';

/// 只摘掉本用例自己那条账号行 + 它自己的 key，绝不触碰真实配置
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
  late LoopbackUpstream upstream;
  late ProviderContainer container;
  late String accountId;
  late String manuscriptId;
  late String chapterId;

  /// 起现场：内存库 + 本机上游 + 「已配置」账号（诊断入口的闸门读
  /// `isLlmConfigured` = 账号行 + key 表齐全，只 override llmClient 顶不掉它）
  Future<void> bootUpstream(
    UpstreamMode mode, {
    String reply = kDiagReply,
  }) async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    // 生产由 appDatabaseProvider 挂载 error_logs 仓库（app_providers.dart:28）；
    // 用例不走 main() 装配，必须显式补这一步，否则 `[diagnosis_failure]` 留痕
    // 只进内存不落库 ⇒ 「失败必须留痕」这条判据在测试里会假红。
    ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
    upstream = await LoopbackUpstream.start(mode, reply: reply);
    final account = await AIAccountRepository(db).createAccount(
      name: 'e2e-loopback',
      baseUrl: upstream.baseUrl,
      model: 'e2e-model',
      apiKey: 'sk-e2e-loopback',
    );
    accountId = account.id;

    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    manuscriptId = await msRepo.createManuscript(title: 'E2E 对话链路稿');
    chapterId = await chRepo.createChapter(
      manuscriptId,
      title: '第一章：楼道',
      content: kLongContent,
    );

    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        // 真 LlmClient（真 Dio / 真 SSE 解析），只把配置指到本机回环上游。
        // 闸门与熔断器各给独立实例：默认用的是 `kSharedLlmGate` 全局单例，
        // 上一例若在途未释放会以「已有请求在途」打死下一例（实测踩到）。
        llmClientProvider.overrideWithValue(
          LlmClient(
            null,
            null,
            () async => LlmConfigValues(
              apiKey: 'sk-e2e-loopback',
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

  /// 收现场：先卸 UI 再 dispose（否则残留控制器会读到已 dispose 的 container），
  /// 账号清理**不走 deleteAccount**（「至少保留一个」会拒删，且 clearAll 会连真实
  /// key map 一起清）——改为删本行 + 只摘掉本行的 key，真实配置零触碰。
  Future<void> tearDownScene(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    container.dispose();
    await _dropAccount(db, accountId);
    await upstream.stop();
    await db.close();
  }

  /// 轮询等待：不依赖固定 sleep，也不在超时里吞掉已发生的事实
  Future<void> waitFor(
    WidgetTester tester,
    bool Function() cond, {
    Duration timeout = const Duration(seconds: 40),
    String? reason,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 120));
      if (cond()) return;
      // 懒加载列表：抖动一下，把未进视口的卡逼出来
      final scrollable = find.byType(Scrollable);
      if (scrollable.evaluate().isNotEmpty) {
        await tester.drag(scrollable.first, const Offset(0, -260));
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
    fail('等待超时：${reason ?? '条件未满足'}');
  }

  Future<int> count(String sql) async {
    final row = await db.customSelect(sql).getSingle();
    return row.data.values.first! as int;
  }

  /// 落库是 fire-and-forget（ErrorHandler 队列异步 flush）⇒ 断言要轮询，
  /// 不能「卡一出现就数行」，否则会把「还没写完」误报成「没留痕」。
  Future<int> awaitCount(
    WidgetTester tester,
    String sql, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final deadline = DateTime.now().add(timeout);
    var last = 0;
    while (DateTime.now().isBefore(deadline)) {
      last = await count(sql);
      if (last > 0) return last;
      await tester.pump(const Duration(milliseconds: 150));
    }
    return last;
  }

  // ── ① 对话：输入 → 发送 → assistant 气泡 + 落库两行 ──────────────
  testWidgets('① 对话一发到底：气泡出现 + messages 两行 + 未标截断', (tester) async {
    await bootUpstream(UpstreamMode.ok, reply: '先把这一段的具体场景告诉我，我们再拆。');
    try {
      await AppStateRepository(db).setQuestionnaireCompleted(true);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ChatPage()),
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      expect(find.byType(TextField), findsWidgets, reason: '对话页应有输入框');
      await tester.enterText(find.byType(TextField).first, '这一段我写得有点干，帮我看看');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.widgetWithIcon(FilledButton, Icons.arrow_upward));
      await tester.pump(const Duration(milliseconds: 300));

      // 等 assistant 内容上屏
      await waitFor(
        tester,
        () => find.textContaining('先把这一段的具体场景告诉我').evaluate().isNotEmpty,
        reason: 'assistant 气泡未出现',
      );

      // ── 三样之二：DB 行 ──
      final rows = await db
          .customSelect(
            'SELECT role, length(content) AS n, truncated FROM messages '
            "WHERE role IN ('user','assistant') ORDER BY timestamp",
          )
          .get();
      expect(
        rows.length,
        greaterThanOrEqualTo(2),
        reason: '至少应有 user + assistant 两行',
      );
      expect(
        rows.where(
          (r) => r.data['role'] == 'assistant' && (r.data['n'] as int) > 0,
        ),
        isNotEmpty,
        reason: 'assistant 行必须有内容',
      );
      expect(
        rows.where((r) => (r.data['truncated'] as int) == 1),
        isEmpty,
        reason: '正常收尾的一轮不许被标成截断',
      );
      // 证明上游真的被调用（不是本地兜底文案）
      expect(upstream.hits, greaterThan(0), reason: '上游零调用');
    } finally {
      await tearDownScene(tester);
    }
  });

  // ── ② 诊断成功：摘要卡 + diagnosis_results 落一行 ────────────────
  testWidgets('② 诊断成功：摘要卡出现 + diagnosis_results 落 1 行', (tester) async {
    await bootUpstream(UpstreamMode.ok);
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
      expect(
        await count('SELECT count(*) AS c FROM diagnosis_results'),
        1,
        reason: '诊断结果应落 1 行',
      );
      expect(
        await count(
          "SELECT count(*) AS c FROM error_logs WHERE message LIKE '%diagnosis_failure%'",
        ),
        0,
        reason: '成功的这一轮不许留失败记录',
      );
    } finally {
      await tearDownScene(tester);
    }
  });

  // ── ③ 诊断空流：失败卡 + reason=empty_stream + 诊断结果不增 ──────
  testWidgets('③ 诊断空流：失败卡 + reason=empty_stream + 无伪造判词', (tester) async {
    await bootUpstream(UpstreamMode.emptyStream);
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
        () => find.byType(DiagnosisFailedCard).evaluate().isNotEmpty,
        reason: '空流后应出失败卡（不许静默）',
      );
      expect(
        await awaitCount(
          tester,
          "SELECT count(*) AS c FROM error_logs WHERE message LIKE '%reason=empty_stream%'",
        ),
        greaterThan(0),
        reason: '失败必须留痕，且原因码为 empty_stream',
      );
      expect(
        await count('SELECT count(*) AS c FROM diagnosis_results'),
        0,
        reason: '空流不得落诊断结果（不许把零产出当判词）',
      );
    } finally {
      await tearDownScene(tester);
    }
  });

  // ── ④ 诊断坏帧：失败卡 + reason=sse_bad_json + 建议不是「上传一段」──
  testWidgets('④ 诊断坏帧：失败卡 + reason=sse_bad_json + 不误劝补内容', (tester) async {
    await bootUpstream(UpstreamMode.badJson);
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
        () => find.byType(DiagnosisFailedCard).evaluate().isNotEmpty,
        reason: '坏帧后应出失败卡',
      );
      expect(
        await awaitCount(
          tester,
          "SELECT count(*) AS c FROM error_logs WHERE message LIKE '%reason=sse_bad_json%'",
        ),
        greaterThan(0),
        reason: '坏帧原因码应为 sse_bad_json',
      );
      // 2026-12-25 修的那条错归因：用户已给正文，不许再劝「上传一段你最近写的文章」
      expect(
        find.text('上传一段你最近写的文章'),
        findsNothing,
        reason: '失败卡建议仍是 legacy ⇒ 错误归因回归',
      );
      expect(
        find.text('原样再试一次（这段不用改）'),
        findsOneWidget,
        reason: '坏帧码应给「原样再试」的建议',
      );
    } finally {
      await tearDownScene(tester);
    }
  });

  // ── ⑤ 对话断流：半截正文上屏 + 「回复中断」提示 + truncated=1 ──────
  // 真机上这条是用户最先看到的症状（首屏那张「回复中断」卡就是它），
  // 但此前只在 widget 层用假 DB 验过；这里验真 Dio/SSE + 真落库那一段。
  testWidgets('⑤ 对话断流：半截内容保留 + 回复中断提示 + truncated=1', (tester) async {
    const half = '先把这一段的具体场景告诉我，我们再拆。';
    await bootUpstream(UpstreamMode.truncate, reply: half);
    try {
      await AppStateRepository(db).setQuestionnaireCompleted(true);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ChatPage()),
        ),
      );
      await tester.pump(const Duration(seconds: 2));

      await tester.enterText(find.byType(TextField).first, '这一段我写得有点干，帮我看看');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.widgetWithIcon(FilledButton, Icons.arrow_upward));
      await tester.pump(const Duration(milliseconds: 300));

      // 半截正文必须留在屏上（断流不等于失败，不许清空用户已经读到的字）
      await waitFor(
        tester,
        () => find.textContaining(half.substring(0, 6)).evaluate().isNotEmpty,
        reason: '断流后已收到的半截内容被清空',
      );
      // 提示行
      await waitFor(
        tester,
        () => find.textContaining('回复中断').evaluate().isNotEmpty,
        reason: '未见 [DONE] 却没给「回复中断」提示 ⇒ 残缺稿被当完整回复',
      );
      // 落库标记：半截正文行 truncated=1；同时必须出一张失败卡
      // （产品口径「半截 + 没解析出诊断」= 传输层失败，不许静默当成功收尾；
      //   所以 assistant 侧会出现两行：正文行 + diagnosis_failed 卡行）
      final rows = await db
          .customSelect(
            "SELECT content, truncated, message_type FROM messages "
            "WHERE role = 'assistant'",
          )
          .get();
      final body = rows
          .where((r) => r.data['message_type'] != 'diagnosis_failed')
          .toList();
      expect(body, isNotEmpty, reason: 'assistant 半截回复必须落库（否则重进就丢）');
      expect(
        body.every((r) => (r.data['truncated'] as int) == 1),
        isTrue,
        reason: '未见 [DONE] 的正文行必须 truncated=1（ADR-0011 跨重启保留）',
      );
      expect(
        rows.where((r) => r.data['message_type'] == 'diagnosis_failed'),
        isNotEmpty,
        reason: '半截且无诊断 ⇒ 必须落失败卡，不许把残缺回复当成功',
      );
    } finally {
      await tearDownScene(tester);
    }
  });
}
