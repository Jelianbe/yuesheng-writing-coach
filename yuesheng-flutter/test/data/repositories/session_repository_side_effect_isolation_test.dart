// ─────────────────────────────────────────────────────────────
// session_repository_side_effect_isolation_test — 卡 A · 副作用隔离
//
// 故障链（真机实证，.ai/team/runs/2026-12-07-诊断流真机根因取证.md）：
//   老库缺 `reflection_question` 表 → addMessage 在同一事务里查该表抛
//   `SqliteException(1): no such table` → **整笔回滚** ⇒ assistant 诊断正文与
//   sessions.preview 一并撤销 ⇒ 屏幕正文消失 + 用户看到「⚠ 发送失败」。
//
// 本文件钉的是**事务边界**，不是抽取规则（抽取规则归
// session_repository_test.dart 的 11 例，本文件不改那个文件）：
//   I1  抽取抛异常 ⇒ messages 行 + preview 已提交、addMessage **不抛**（缺表形态）
//   I2  抽取抛异常 ⇒ reflection_question **恰 0 行**（写入中途失败的回滚原子性）
//   I3  抽取失败必须留痕（error_logs 有 category=database 且含「思考题抽取失败」）
//   I4  正常库下抽取仍工作（防「为了解耦把抽取整条删掉」的假绿）
//   I5  正常库下签名/返回值不变（addMessage 仍返回非空 id）
//
// ★ I1 的红因必须是真的：施工前在原实现上跑，失败点是「addMessage 抛异常」
//   与「messages 行不存在」，不是编译错、不是夹具没建好。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/contracts/service_ports_registry.dart';
import 'package:writingcoach/services/error_capture_port_adapter.dart';
import 'package:writingcoach/services/error_handler.dart';

/// 一条确定能通过门限的思考题（去问号后 17 字、0 符号）。
const String _kGoodQuestion = '你觉得这一段最想留给读者的是什么？';

/// 第二条合法问句，用于制造「第一句写成、第二句写入失败」的半成品场景。
const String _kSecondQuestion = '你写这一句的时候心里在想着谁呢？';

void main() {
  late AppDatabase db;
  late SessionRepository repo;
  late String sessionId;

  setUp(() async {
    ErrorHandler.instance.resetForTesting();
    // 批 3 端口倒置：仓储经注册表取留痕适配器，否则 captureError 落空实现。
    bindErrorCapturePort(const ErrorCapturePortAdapter());
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    sessionId = await repo.createBlankSession();
  });

  tearDown(() async {
    resetServicePortsForTest();
    ErrorHandler.instance.resetForTesting();
    await db.close();
  });

  /// 已落库的 messages 行（按 id 稳定排序，避免并发写入影响断言）。
  Future<List<Message>> messagesOf(String sid) =>
      (db.select(db.messages)..where((t) => t.sessionId.equals(sid))).get();

  /// 会话当前 preview（证明 preview 与消息同一笔提交）。
  Future<String?> previewOf(String sid) async {
    final row = await (db.select(
      db.sessions,
    )..where((t) => t.id.equals(sid))).getSingleOrNull();
    return row?.preview;
  }

  /// 把 `reflection_question` 整表删掉 —— 复刻「存量老库从未建过该表」。
  Future<void> dropReflectionTable() async {
    await db.customStatement('DROP TABLE reflection_question');
  }

  /// 注入「第二条问句插入必失败」的触发器 —— 制造写入中途失败，
  /// 用于验证抽取事务的**全有或全无**（I2）。
  Future<void> failOnSecondQuestionInsert() async {
    await db.customStatement('''
      CREATE TRIGGER _t_fail_second_q BEFORE INSERT ON reflection_question
      WHEN NEW.question = '$_kSecondQuestion'
      BEGIN SELECT RAISE(ABORT, 'injected-extract-failure'); END
    ''');
  }

  group('I1 缺表：消息先提交，抽取失败不牵连', () {
    test('I1 抽取因缺表抛异常 → messages 行与 preview 仍在，addMessage 不抛', () async {
      await dropReflectionTable();
      // 夹具自证：表在调用前必须真的不存在，否则本判据什么都没测到。
      expect(
        await db.tableExists('reflection_question'),
        isFalse,
        reason: '夹具自证：reflection_question 必须先不存在，否则测的不是缺表形态',
      );

      late String messageId;
      // ★ 核心断言：不得抛。施工前这里抛 SqliteException(1) no such table。
      // 内容**必须含合法问句**：否则抽取在「无候选问句」处早退、根本不查表，
      // 缺表路径走不到 ⇒ 本判据会假绿（实测踩过一次，红臂不红）。
      messageId = await repo.addMessage(
        sessionId,
        'assistant',
        '写作没有捷径。$_kGoodQuestion',
      );

      expect(messageId, isNotEmpty, reason: 'addMessage 返回值契约：非空 uuid');

      final rows = await messagesOf(sessionId);
      expect(
        rows.map((r) => r.id),
        contains(messageId),
        reason:
            '★ 本次解耦的唯一目的：抽取失败时 assistant 消息**必须已落库**。'
            '此条红说明抽取异常仍在回滚主数据（事务边界未分开）',
      );
      expect(
        rows.single.content,
        '写作没有捷径。$_kGoodQuestion',
        reason: '正文逐字落库，不被降级/截断',
      );
      expect(
        await previewOf(sessionId),
        '写作没有捷径。$_kGoodQuestion',
        reason: 'preview 与消息在同一笔事务里提交，二者必须同生共死',
      );
    });
  });

  group('I2 写入中途失败：抽取不留半成品', () {
    test('I2 第一条写成、第二条插入失败 → reflection_question 恰 0 行', () async {
      await failOnSecondQuestionInsert();
      // 夹具自证：触发器真的在，否则「0 行」可能只是抽取根本没跑。
      final triggerCount = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='trigger' "
            "AND name='_t_fail_second_q'",
          )
          .get();
      expect(triggerCount.length, 1, reason: '夹具自证：注入的失败触发器必须存在');

      // ★ 两句之间必须用**换行**（或 。！）分隔，不能直接连写：
      // 连写会落进同一分片，按「一个分片内多个问号取整句不拆」合成 1 条，
      // 触发器永远不命中 ⇒ 本判据测不到「第二条失败」（实测踩过一次）。
      const content = '$_kGoodQuestion\n$_kSecondQuestion';
      // 两条问句都必须先被判为合法 —— 否则失败的是门限、不是第二句插入。
      expect(
        content.split(RegExp(r'[。！!\n]')).where((s) => s.trim().isNotEmpty),
        <String>[_kGoodQuestion, _kSecondQuestion],
        reason: '口径锚：本内容恰好切成 2 个候选分片，且两片各自合法',
      );

      final messageId = await repo.addMessage(sessionId, 'assistant', content);

      expect(
        await messagesOf(sessionId),
        hasLength(1),
        reason: '消息已落库（与 I1 同一条不变式，此处验证的是另一个失败点）',
      );
      expect(messageId, isNotEmpty);

      final persisted = await db.select(db.reflectionQuestions).get();
      expect(
        persisted,
        isEmpty,
        reason:
            '★ 抽取自带事务：第 2 句写入失败时第 1 句必须一并回滚 ⇒ 恰 0 行。'
            '此条红说明抽取事务不原子，会留下半成品行',
      );
      expect(
        persisted.map((r) => r.question),
        isNot(contains(_kGoodQuestion)),
        reason: '第一句虽已写成也必须被回滚（正是「半成品」的定义）',
      );
    });
  });

  group('I3 抽取失败留痕', () {
    test('I3 缺表导致抽取失败 → error_logs 留痕且 category=database', () async {
      final logRepo = ErrorLogRepository(db);
      ErrorHandler.instance.attachRepository(logRepo);
      await dropReflectionTable();

      // 内容必须含合法问句：无候选问句时抽取早退、不查表，缺表路径走不到（同 I1）。
      await repo.addMessage(sessionId, 'assistant', '写作没有捷径。$_kGoodQuestion');
      // captureError 走 unawaited(_persist) ⇒ 必须让异步队列跑完再查。
      await pumpEventQueue();

      final logs = await logRepo.queryErrorLogs();
      expect(logs, isNotEmpty, reason: '★ 抽取失败必须留痕 —— 静默降级会让「表缺失」变成永久不可观测缺陷');
      final hit = logs.where(
        (e) => e.category == 'database' && e.message.contains('思考题抽取失败'),
      );
      expect(
        hit,
        isNotEmpty,
        reason:
            '留痕内容须可归因：category 必须是 database、message 含「思考题抽取失败」，'
            '否则线上无法把它与别的 DB 写失败区分开',
      );
    });
  });

  group('I4/I5 正常库：抽取与签名不受解耦影响（防误删）', () {
    test('I4 正常库下 assistant+chat 仍抽出思考题（防「整条删掉」假绿）', () async {
      await repo.addMessage(sessionId, 'assistant', '写作没有捷径。$_kGoodQuestion');

      final rows = await db.select(db.reflectionQuestions).get();
      expect(
        rows.map((r) => r.question),
        <String>[_kGoodQuestion],
        reason:
            '★ 阳性对照：解耦不得改变成功路径行为（逐字与 session_repository_test.dart '
            '的 #A1 一致）；此条红说明抽取被删/接线断了，I1–I3 的绿都不作数',
      );
    });

    test('I4b 同 (messageId, question) 仍去重只留 1 行', () async {
      await repo.addMessage(
        sessionId,
        'assistant',
        '$_kGoodQuestion。$_kGoodQuestion',
      );

      final rows = await db.select(db.reflectionQuestions).get();
      expect(rows, hasLength(1), reason: '去重语义不变（对齐既有 #C1）；迁库不得丢这条行为');
    });

    test('I5 user 角色 / 非 chat 类型不触发抽取，且返回值签名不变', () async {
      final asUser = await repo.addMessage(sessionId, 'user', _kGoodQuestion);
      final asCard = await repo.addMessage(
        sessionId,
        'assistant',
        _kGoodQuestion,
        messageType: 'card',
      );

      expect(asUser, isNotEmpty, reason: '返回值仍是 uuid（签名零改动）');
      expect(asCard, isNotEmpty);
      expect(
        await db.select(db.reflectionQuestions).get(),
        isEmpty,
        reason: '接线条件不变：仅 assistant + chat 抽取',
      );
      // 阳性对照：同一库同一内容，assistant+chat 必须抽得出来。
      await repo.addMessage(sessionId, 'assistant', _kGoodQuestion);
      expect(
        (await db.select(db.reflectionQuestions).get()).map((r) => r.question),
        <String>[_kGoodQuestion],
        reason: '阳性对照失败 ⇒ 上面两个「0 行」可能只是抽取链路整条断了',
      );
    });
  });
}
