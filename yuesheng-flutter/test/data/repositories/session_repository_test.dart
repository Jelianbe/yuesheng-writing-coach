// ─────────────────────────────────────────────────────────────
// session_repository_test — E-8 思考题抽取（_extractReflectionQuestions）
//
// 覆盖对象：lib/data/repositories/session_repository.dart:430-474 的私有方法
//   `_extractReflectionQuestions`。唯一入口是 `addMessage(role: 'assistant',
//   messageType: 'chat')` —— 本文件全部用例都走这条真实入口，不直调私有方法。
//
// 缺陷（T-20261206-01 AC2 根因，L4 探针已 E1 实测）：
//   旧实现 `content.split(RegExp(r'[。！？!?\n]'))` 把**问号也当分隔符**，而
//   `RegExp.split` 会丢弃分隔符 ⇒ 每个分片都不可能含问号 ⇒ `hasQuestion` 恒 false
//   ⇒ reflection_questions 表永远 0 行 ⇒ growth_page 思考题列表恒空。
//
// 修法：问号移出分隔集 + 判据改为「以问号结尾」+ 长度门限只测去问号后的正文。
//
// ★ 每条负例自带阳性对照（`_expectPipelineAlive`）：断言「提不出题」之后，立刻用
//   同一库、同一入口提取一条**确定合法**的问句，必须提出 1 条。缺这一步，
//   「0 条」与「抽取链路根本没跑」外观完全相同 —— 那不是证据，是假绿。
//
// ★ 期望侧一律钉**字面量**，不调用生产函数生成期望值（否则断言永真）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';

/// 一条确定能通过的思考题：中文问号结尾，去问号后正文远在 8–80 区间、0 个符号。
const String _kGoodQuestion = '你觉得这一段最想留给读者的是什么？';

void main() {
  late AppDatabase db;
  late SessionRepository repo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = SessionRepository(db);
    sessionId = await repo.createBlankSession();
  });

  tearDown(() async {
    await db.close();
  });

  /// 走真实入口落一条消息并返回本会话已入库的思考题原文（按入库顺序）。
  Future<List<String>> extract(
    String content, {
    String role = 'assistant',
    String messageType = 'chat',
  }) async {
    await repo.addMessage(sessionId, role, content, messageType: messageType);
    final rows = await (db.select(
      db.reflectionQuestions,
    )..where((t) => t.sessionId.equals(sessionId))).get();
    return rows.map((t) => t.question).toList();
  }

  /// 阳性对照：证明「抽取链路此刻真的在跑」。每条负例断言之后必须调用。
  Future<void> expectPipelineAlive() async {
    final got = await extract(_kGoodQuestion);
    expect(
      got,
      contains(_kGoodQuestion),
      reason: '阳性对照失败：一条明确合法的问句没被抽出来 ⇒ 本次「0 条」读数不可信',
    );
  }

  group('正例 — 问号句被抽出', () {
    test('#A1 中文问号结尾且正文长度合法 → 提出 1 条，陈述句不入选', () async {
      final got = await extract('写作没有捷径。$_kGoodQuestion');

      expect(got, <String>[
        _kGoodQuestion,
      ], reason: '只提出问号那一句（保留句尾问号），前面以句号收尾的陈述句不入选');
    });

    test('#A2 英文问号 ? 结尾 → 同样提出 1 条', () async {
      const english = 'What do you want readers to remember?';

      final got = await extract('写作没有捷径。$english');

      expect(got, <String>[english], reason: '英文问号与中文问号等价');
    });

    test('#A3 问号句以感叹号/换行分隔时仍能提出（切句边界）', () async {
      final got = await extract('$_kGoodQuestion！下一段\n$_kGoodQuestion');

      expect(got, <String>[
        _kGoodQuestion,
      ], reason: '！与换行都是分句边界；重复的同文问句按去重只留 1 行');
    });
  });

  group('负例 — 不该抽的情况（每条自带阳性对照）', () {
    test('#B1 只有句号/感叹号、无问号 → 0 条', () async {
      final got = await extract('写作没有捷径。多读多写才是唯一的路！真的。');

      expect(got, isEmpty, reason: '不含问号的陈述句/感叹句不应入选');
      await expectPipelineAlive();
    });

    test('#B2 问号句但去问号后正文 <8 字 → 0 条', () async {
      final got = await extract('写作没有捷径。你觉得呢？');

      expect(got, isEmpty, reason: '正文「你觉得呢」4 字 < 8，属短促问句，应被长度下限滤掉');
      await expectPipelineAlive();
    });

    test('#B3 ★ 边界：含问号共 8 字符、但去问号后仅 7 字 → 0 条', () async {
      const seven = '写作真的很难吗';
      expect(
        seven.length,
        7,
        reason: '口径锚：Dart String.length 数的是 UTF-16 码元，7 个汉字 = 7',
      );

      final got = await extract('写作没有捷径。$seven？');

      expect(got, isEmpty, reason: '长度门限只测去问号后的正文；「7 字 + 问号 = 8 字符」不得蒙过下限');
      await expectPipelineAlive();
    });

    test('#B4 正文 >80 字 → 0 条；恰好 80 字 → 提出 1 条（钉住上限位置）', () async {
      final eighty = List.filled(80, '你').join();
      final over = List.filled(81, '你').join();
      expect(eighty.length, 80, reason: '口径锚：80 个汉字 = 80 个 UTF-16 码元');
      expect(over.length, 81);

      final tooLong = await extract('$over？');
      expect(tooLong, isEmpty, reason: '正文 81 字 > 80，属复合句，应被上限滤掉');

      final exact = await extract('$eighty？');
      expect(exact, <String>[
        '$eighty？',
      ], reason: '恰好 80 字必须在册 —— 否则「0 条」可能只是上限写得更低');
    });

    test('#B5 问号句但符号 >2 个 → 0 条', () async {
      final got = await extract('写作没有捷径。你觉得 `a{}` 和 `<b>` 是什么？');

      expect(
        got,
        isEmpty,
        reason: '该句符号 6 个（2×` + {} + <>）> 2，正文长度本身合法，故只能是符号门限把它拦下',
      );
      await expectPipelineAlive();
    });

    test('#B6 分片内含多个问号 → 取整句不拆（1 条，不切成 2 条）', () async {
      const twoQuestions = '你为什么这样写？你当时在想什么？';

      final got = await extract('写作没有捷径。$twoQuestions');

      expect(got, <String>[
        twoQuestions,
      ], reason: '一个分片内多个问号按**整句**入库（已固定在测试里的行为选择），不拆成两条');
    });
  });

  group('落库与接线', () {
    test('#C1 同一消息内重复的同一问句 → 去重只留 1 行', () async {
      final got = await extract('$_kGoodQuestion。$_kGoodQuestion');

      expect(got, <String>[
        _kGoodQuestion,
      ], reason: '同 (messageId, question) 去重；同句两次出现只入 1 行');
      final all = await db.select(db.reflectionQuestions).get();
      expect(all.length, 1, reason: '全表也只能有 1 行');
    });

    test('#C2 接线：user 角色 / 非 chat 类型不抽取，assistant + chat 必须抽（阳性对照）', () async {
      final asUser = await extract(_kGoodQuestion, role: 'user');
      expect(asUser, isEmpty, reason: 'user 消息不触发思考题抽取');

      final asCard = await extract(_kGoodQuestion, messageType: 'card');
      expect(asCard, isEmpty, reason: '非 chat 类型（卡片）不触发抽取');

      final asAssistant = await extract(_kGoodQuestion);
      expect(asAssistant, <String>[
        _kGoodQuestion,
      ], reason: '阳性对照：assistant + chat 必须抽取 —— 否则上面两个「0 条」可能只是接线整条断了');
    });
  });
}
