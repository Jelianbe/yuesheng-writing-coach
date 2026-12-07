// ─────────────────────────────────────────────────────────────
// reflection_question_extractor.dart — E-8 思考题抽取（**自带事务**）
//
// 为什么独立成库（卡 A · 事务边界解耦）
// ------------------------------------
// 原实现把抽取调用挂在 `SessionRepository.addMessage` 的**同一个事务**里：
//   insert messages → update sessions.preview → select reflection_question
// 老库缺 `reflection_question` 表时第三段抛 `SqliteException(1): no such table`
// ⇒ **整笔回滚**：assistant 诊断正文与 sessions.preview 一并撤销 ⇒ 屏幕上已渲染
// 的正文消失、用户看到「⚠ 发送失败」（真机 logcat 实证，见
// `.ai/team/runs/2026-12-07-诊断流真机根因取证.md`）。
//
// 事务边界必须同时满足两条：
//   ① 消息落库**先提交**，抽取在其后独立执行 ⇒ 抽取失败不可能回滚消息；
//   ② 抽取**自带事务**，多行要么全成要么全不成 ⇒ 失败不留半成品行。
// 失败只留痕（由调用方 `ErrorHandler.captureError`），**绝不 rethrow**。
//
// 本文件是**真 library**（不是 `part`、不是 `extension`）：只读公共符号
// （`AppDatabase` / `generateUuid` / 生成表类），无任何家族私有依赖。
//
// ★ 与 `schema_self_heal.dart` 的关系：那边是「把缺的表补回来」（治存量库），
//   这边是「表补不回来也不能吃掉消息」（防御性解耦）。两者独立成立，互不代偿。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';

import '../database/database.dart';
import '../database/utils.dart';

/// 从 AI 回复中提取反思性问题并落库（策略：以问号结尾、正文 8-80 字，
/// 排除技术性问句，同 (messageId, question) 去重）。
///
/// 唯一入口是 [SessionRepository.addMessage]（role=assistant 且
/// messageType=chat），本类不对外暴露别的写路径。
class ReflectionQuestionExtractor {
  final AppDatabase _db;
  ReflectionQuestionExtractor(this._db);

  /// 抽取并落库。**失败向上抛**（含「表不存在」），由调用方决定留痕与降级——
  /// 本类不吞异常，否则「表缺失」这类系统性缺陷会变成永久静默。
  ///
  /// 多行写入包在一个事务里：任一行失败整批回滚 ⇒ `reflection_question`
  /// 恒为「全有或全无」，不会因为第 N 句失败而留下前 N-1 句半成品。
  Future<void> extractAndPersist({
    required String sessionId,
    required String messageId,
    required String content,
  }) async {
    final questions = parseReflectionQuestions(content);
    if (questions.isEmpty) return;
    await _db.transaction(() async {
      for (final q in questions) {
        await _insertIfAbsent(sessionId, messageId, q);
      }
    });
  }

  /// 同 (messageId, question) 已存在则跳过；否则插入一行。
  Future<void> _insertIfAbsent(
    String sessionId,
    String messageId,
    String q,
  ) async {
    final exists =
        await (_db.select(_db.reflectionQuestions)..where(
              (t) => t.messageId.equals(messageId) & t.question.equals(q),
            ))
            .getSingleOrNull();
    if (exists != null) return;
    await _db
        .into(_db.reflectionQuestions)
        .insert(
          ReflectionQuestionsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: Value(messageId),
            question: q,
          ),
        );
  }
}

/// 纯函数：把一段 AI 回复切成候选问句并过门限（无 I/O，可独立单测）。
///
/// 判据（逐字沿用 T-20261206-01 修复后的实现）：
///   · 切句分隔集为 `[。！!\n]` —— ★ **问号不能进分隔集**：`RegExp.split`
///     丢弃分隔符，分片就永远不可能以问号结尾 ⇒ 提取结果恒为空
///     （T-20261206-01 AC2 根因，表恒 0 行）；
///   · 必须「以问号结尾」（？/ ? 都支持），一个分片内多个问号**取整句不拆**；
///   · 长度门限只测**去问号后的正文**（7 字 + 问号 = 8 字符仍须滤掉），8-80；
///   · 符号数 > 2 的技术性问句排除。
List<String> parseReflectionQuestions(String content) {
  final questions = <String>[];
  final sentences = content.split(RegExp(r'[。！!\n]'));
  for (final s in sentences) {
    final trimmed = s.trim();
    if (trimmed.isEmpty) continue;
    if (!trimmed.endsWith('？') && !trimmed.endsWith('?')) continue;
    final core = trimmed.replaceFirst(RegExp(r'[？?]+$'), '');
    if (core.length < 8 || core.length > 80) continue;
    final symbolCount = RegExp(r'[`{}\[\]<>\\=]').allMatches(trimmed).length;
    if (symbolCount > 2) continue;
    questions.add(trimmed);
  }
  return questions;
}
