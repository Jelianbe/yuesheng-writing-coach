// ─────────────────────────────────────────────────────────────
// SessionRepository — 会话 DAO + 消息 DAO
// 复刻 yuesheng-android/src/db/dao/basic-dao.ts 的 sessions + messages 部分
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import '../database/database.dart';
import '../database/utils.dart';
import 'repository_write_guard.dart';
import '../../services/error_handler.dart';
import '../../services/manuscript_scope.dart';

class SessionRepository {
  final AppDatabase _db;
  SessionRepository(this._db);

  // ════════════ Sessions ════════════

  /// 创建空白会话，返回 id
  /// 复刻 createBlankSession(title?)
  ///
  /// ADR-C71 §3.3：beginnerLevel 是用户级学习属性（N 系课程进度坐标），
  /// 新会话继承全库最新非空值，否则零基础学员每段新对话都要重新赌
  /// LLM 块回填（N-1）。phase/subphase/attitudeLevel 维持会话级，不继承。
  Future<String> createBlankSession({String? title}) =>
      guardRepoWrite('session', 'createBlankSession', () async {
        final id = generateUuid();
        final now = nowSec();
        final inheritedLevel = await _latestBeginnerLevel();
        await _db.transaction(() async {
          await _db
              .into(_db.sessions)
              .insert(
                SessionsCompanion.insert(
                  id: id,
                  title: Value(title ?? '新建会话'),
                  preview: const Value(''),
                  diagnosisSummary: const Value('{}'),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              );
          // 同步创建 teaching_state 行（INSERT OR IGNORE，默认 P0_ENGAGE）
          await _db
              .into(_db.teachingState)
              .insertOnConflictUpdate(
                TeachingStateCompanion.insert(
                  id: generateUuid(),
                  sessionId: id,
                  currentPhase: const Value('P0_ENGAGE'),
                  // ADR-C71 §3.3：beginnerLevel 用户级继承
                  beginnerLevel: inheritedLevel == null
                      ? const Value.absent()
                      : Value(inheritedLevel),
                  updatedAt: Value(now),
                ),
              );
        });
        return id;
      });

  /// 新建或复用一个无消息的自由会话（真机反馈三批#4：反复点「+」不再堆积空会话）
  ///
  /// 复用条件：manuscriptId IS NULL（自由对话，不串章节/作品会话）且 messages 表无记录。
  /// 找不到才 createBlankSession。
  Future<String> createOrReuseBlankSession() =>
      guardRepoWrite('session', 'createOrReuseBlankSession', () async {
        final activeIds =
            await (_db.selectOnly(_db.messages)
                  ..addColumns([_db.messages.sessionId]))
                .map((r) => r.read(_db.messages.sessionId))
                .get();
        final activeSet = activeIds.toSet();
        final candidates =
            await (_db.select(_db.sessions)
                  ..where((t) => t.manuscriptId.isNull())
                  ..orderBy([
                    (t) => OrderingTerm(
                      expression: t.updatedAt,
                      mode: OrderingMode.desc,
                    ),
                  ]))
                .get();
        for (final s in candidates) {
          if (!activeSet.contains(s.id)) return s.id;
        }
        return createBlankSession();
      });

  /// 全库最新非空 beginnerLevel（ADR-C71；无任何历史时返回 null）
  Future<String?> _latestBeginnerLevel() async {
    final row =
        await (_db.select(_db.teachingState)
              ..where((t) => t.beginnerLevel.isNotNull())
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.updatedAt,
                  mode: OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .getSingleOrNull();
    return row?.beginnerLevel;
  }

  /// 获取或创建稿件/章节关联会话
  /// 复刻 getOrCreateSessionForManuscript(manuscriptId, chapterId?)
  /// 逻辑：先查是否有 session.manuscript_id == manuscriptId，有则复用；否则新建 + 建主引用
  Future<String> getOrCreateSessionForManuscript(
    String manuscriptId, {
    String? chapterId,
  }) => guardRepoWrite('session', 'getOrCreateSessionForManuscript', () async {
    // 先查现有会话
    final existing =
        await (_db.select(_db.sessions)
              ..where((t) => t.manuscriptId.equals(manuscriptId))
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.updatedAt,
                  mode: OrderingMode.desc,
                ),
              ])
              ..limit(1))
            .getSingleOrNull();

    if (existing != null) return existing.id;

    // 新建会话（建会话 + 建 teaching_state + 建冗余缓存 + 建引用，整体包事务，避免半完成态）
    final sessionId = await _db.transaction(() async {
      final sid = await createBlankSession(title: '新建会话');

      // 写入冗余缓存 + 主引用
      await (_db.update(_db.sessions)..where((t) => t.id.equals(sid))).write(
        SessionsCompanion(
          manuscriptId: Value(manuscriptId),
          chapterId: chapterId != null
              ? Value(chapterId)
              : const Value.absent(),
          updatedAt: Value(nowSec()),
        ),
      );

      // 建主引用（session_reference）
      await _db
          .into(_db.sessionReferences)
          .insertOnConflictUpdate(
            SessionReferencesCompanion.insert(
              id: generateUuid(),
              sessionId: sid,
              refType: 'manuscript',
              refId: manuscriptId,
              isPrimary: const Value(1),
              createdAt: Value(nowSec()),
            ),
          );
      if (chapterId != null) {
        await _db
            .into(_db.sessionReferences)
            .insertOnConflictUpdate(
              SessionReferencesCompanion.insert(
                id: generateUuid(),
                sessionId: sid,
                refType: 'chapter',
                refId: chapterId,
                isPrimary: const Value(1),
                createdAt: Value(nowSec()),
              ),
            );
      }

      return sid;
    });

    return sessionId;
  });

  /// 获取或创建章节级隔离会话
  /// 每个 chapter 拥有独立会话，诊断/对话互不污染
  /// 逻辑：先查 session.chapter_id == chapterId，有则复用；否则新建 + 建主引用
  /// ADR-C81：本方法只在「真正产生内容」时调用（发送/诊断/观察）——
  /// 打开教练面板不再触发创建（懒创建），打开路径请用 [findSessionForChapter]。
  Future<String> getOrCreateSessionForChapter(
    String manuscriptId,
    String chapterId,
  ) async {
    final existing = await findSessionForChapter(chapterId);
    if (existing != null) return existing.id;
    final chapterTitle = await _resolveChapterTitle(chapterId);
    return _createChapterSession(manuscriptId, chapterId, chapterTitle);
  }

  /// 按 chapter_id 查最近更新的现有会话（R-019 拆出）。
  /// ADR-C81：懒创建的「只查不建」路径——教练面板打开时用它加载已有会话，
  /// 查不到返回 null 且**不落库**，首次发送/诊断/观察才走 getOrCreate。
  Future<SessionRow?> findSessionForChapter(String chapterId) async {
    return (_db.select(_db.sessions)
          ..where((t) => t.chapterId.equals(chapterId))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
          ])
          ..limit(1))
        .getSingleOrNull();
  }

  /// 会话存在性校验（D2：sendMessage 落库前防御）。
  ///
  /// 会话可能已被删除/清库（ADR-C81 懒创建下 UI 可能持有过期 ID），
  /// 直接 INSERT messages 会触发外键约束失败且报错不可读——
  /// 落库前先显式校验，不存在返回 false（空 ID 同样视为不存在），
  /// 由调用方决定抛错/回退。
  Future<bool> sessionExists(String sessionId) async {
    if (sessionId.isEmpty) return false;
    final row = await (_db.select(
      _db.sessions,
    )..where((t) => t.id.equals(sessionId))).getSingleOrNull();
    return row != null;
  }

  /// 解析章节标题（失败降级为空串，不影响会话创建，R-019 拆出）。
  Future<String> _resolveChapterTitle(String chapterId) async {
    String chapterTitle = '';
    try {
      final chapter = await (_db.select(
        _db.chapters,
      )..where((t) => t.id.equals(chapterId))).getSingleOrNull();
      chapterTitle = chapter?.title ?? '';
    } catch (e, st) {
      // 此前为空 catch，会话名异常时无从追溯，此处补可观测性。
      debugPrint('[SessionRepo] 章节标题查询失败，会话名回退: error=$e');
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: '章节标题查询失败，会话名回退为「章节会话」',
        context: {'chapterId': chapterId, 'error': '$e'},
        stack: '$st',
      );
    }
    return chapterTitle;
  }

  /// 事务创建章节会话 + 冗余缓存 + 主次引用（R-019 拆出）。
  Future<String> _createChapterSession(
    String manuscriptId,
    String chapterId,
    String chapterTitle,
  ) => guardRepoWrite('session', '_createChapterSession', () async {
    return _db.transaction(() async {
      final sid = await createBlankSession(
        title: chapterTitle.trim().isEmpty ? '章节会话' : '诊断·$chapterTitle',
      );
      await (_db.update(_db.sessions)..where((t) => t.id.equals(sid))).write(
        SessionsCompanion(
          manuscriptId: Value(manuscriptId),
          chapterId: Value(chapterId),
          updatedAt: Value(nowSec()),
        ),
      );
      await _db
          .into(_db.sessionReferences)
          .insertOnConflictUpdate(
            SessionReferencesCompanion.insert(
              id: generateUuid(),
              sessionId: sid,
              refType: 'chapter',
              refId: chapterId,
              isPrimary: const Value(1),
              createdAt: Value(nowSec()),
            ),
          );
      await _db
          .into(_db.sessionReferences)
          .insertOnConflictUpdate(
            SessionReferencesCompanion.insert(
              id: generateUuid(),
              sessionId: sid,
              refType: 'manuscript',
              refId: manuscriptId,
              isPrimary: const Value(0),
              createdAt: Value(nowSec()),
            ),
          );
      return sid;
    });
  });

  /// 列出所有会话（按 updated_at DESC）
  /// 复刻 listSessions()
  Future<List<SessionRow>> listSessions() async {
    return (_db.select(_db.sessions)..orderBy([
          (t) => OrderingTerm(expression: t.pinned, mode: OrderingMode.desc),
          (t) => OrderingTerm(expression: t.updatedAt, mode: OrderingMode.desc),
        ]))
        .get();
  }

  /// 列出会话 + 教学阶段（LEFT JOIN teaching_state）
  /// 复刻 listSessionsWithPhase()
  Future<List<SessionWithPhase>> listSessionsWithPhase() async {
    final query =
        _db.select(_db.sessions).join([
          leftOuterJoin(
            _db.teachingState,
            _db.teachingState.sessionId.equalsExp(_db.sessions.id),
          ),
        ])..orderBy([
          OrderingTerm(
            expression: _db.sessions.pinned,
            mode: OrderingMode.desc,
          ),
          OrderingTerm(
            expression: _db.sessions.updatedAt,
            mode: OrderingMode.desc,
          ),
        ]);

    final rows = await query.get();
    return rows.map((row) {
      final session = row.readTable(_db.sessions);
      final state = row.readTableOrNull(_db.teachingState);
      return SessionWithPhase(
        session: session,
        currentPhase: state?.currentPhase,
      );
    }).toList();
  }

  /// 列出与某作品相关的会话（详情页「相关对话」Tab 数据源）
  ///
  /// 命中规则见 [collectManuscriptSessionIds]（批次 A 起由共享查询提供，
  /// 与书籍级诊断聚合同一真源，避免同语义双实现）。
  ///
  /// 排序：按 sessions.updated_at 降序（活跃度 = 最后活动时间）
  Future<List<SessionWithPhase>> listRelatedSessions(
    String manuscriptId,
  ) async {
    final hitIds = await collectManuscriptSessionIds(_db, manuscriptId);
    if (hitIds.isEmpty) return const [];
    return _querySessionsWithPhase(hitIds);
  }

  /// 按 [hitIds] 查会话并左连接教学阶段，按活跃度（updated_at 降序）返回。
  ///
  /// R-019：由 [listRelatedSessions] 抽出。
  Future<List<SessionWithPhase>> _querySessionsWithPhase(
    Set<String> hitIds,
  ) async {
    final query =
        _db.select(_db.sessions).join([
            leftOuterJoin(
              _db.teachingState,
              _db.teachingState.sessionId.equalsExp(_db.sessions.id),
            ),
          ])
          ..where(_db.sessions.id.isIn(hitIds))
          ..orderBy([
            OrderingTerm(
              expression: _db.sessions.updatedAt,
              mode: OrderingMode.desc,
            ),
          ]);

    final rows = await query.get();
    return rows.map((row) {
      final session = row.readTable(_db.sessions);
      final state = row.readTableOrNull(_db.teachingState);
      return SessionWithPhase(
        session: session,
        currentPhase: state?.currentPhase,
      );
    }).toList();
  }

  // ════════════ Messages ════════════

  /// 添加消息（事务：插消息 + 更新 sessions.preview/updated_at）
  /// 复刻 addMessage(sessionId, role, content, messageType?)
  /// 只有 messageType === 'chat' 才更新 preview
  /// [referencesJson]：本消息携带的 @ 引用快照（JSON 数组字符串，
  /// 批次71 @ 引用可视化——气泡底部展示引用徽章）
  Future<String> addMessage(
    String sessionId,
    String role,
    String content, {
    String messageType = 'chat',
    String? referencesJson,
  }) => guardRepoWrite('session', 'addMessage', () async {
    final id = generateUuid();
    final now = nowSec();

    return _db.transaction(() async {
      await _db
          .into(_db.messages)
          .insert(
            MessagesCompanion.insert(
              id: id,
              sessionId: sessionId,
              role: role,
              content: content,
              timestamp: Value(now),
              messageType: Value(messageType),
              referencesJson: Value(referencesJson),
            ),
          );

      // 只有 chat 类型才更新 preview（卡片类消息不污染列表预览）
      if (messageType == 'chat') {
        final preview = content.length > 50
            ? content.substring(0, 50)
            : content;
        await (_db.update(
          _db.sessions,
        )..where((t) => t.id.equals(sessionId))).write(
          SessionsCompanion(preview: Value(preview), updatedAt: Value(now)),
        );
      } else {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(updatedAt: Value(now)));
      }

      // E-8：从 assistant 消息中提取思考题（间隔重复回收）
      if (role == 'assistant' && messageType == 'chat') {
        await _extractReflectionQuestions(sessionId, id, content);
      }
      return id;
    });
  });

  /// E-8：从 AI 回复中提取反思性问题并落库（策略：以问号结尾、正文 8-80 字，排除技术性问句）
  Future<void> _extractReflectionQuestions(
    String sessionId,
    String messageId,
    String content,
  ) async {
    final questions = <String>[];
    // 按句号/感叹号/换行切句。★ 问号不能进分隔集：RegExp.split 丢弃分隔符，分片就
    // 不可能以问号结尾（T-20261206-01 AC2 根因，表恒 0 行）
    final sentences = content.split(RegExp(r'[。！!\n]'));
    for (final s in sentences) {
      final trimmed = s.trim();
      if (trimmed.isEmpty) continue;
      // 必须「以问号结尾」（？/ ? 都支持）；多问号分片取整句不拆
      if (!trimmed.endsWith('？') && !trimmed.endsWith('?')) continue;
      // 长度门限只测去问号后的正文（7 字 + 问号 = 8 字符仍须滤掉）
      final core = trimmed.replaceFirst(RegExp(r'[？?]+$'), '');
      if (core.length < 8 || core.length > 80) continue;
      // 排除纯技术性问句（含代码/符号过多）
      final symbolCount = RegExp(r'[`{}\[\]<>\\=]').allMatches(trimmed).length;
      if (symbolCount > 2) continue;
      questions.add(trimmed);
    }
    if (questions.isEmpty) return;

    for (final q in questions) {
      final exists =
          await (_db.select(_db.reflectionQuestions)..where(
                (t) => t.messageId.equals(messageId) & t.question.equals(q),
              ))
              .getSingleOrNull();
      if (exists == null) {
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
  }

  /// 更新消息内容（quiz 答题状态内联持久化，按 messageId 关联）
  /// 仅重写 content 列；不更新 preview/sessions（卡片类消息不污染列表预览）。
  Future<void> updateMessageContent(String messageId, String content) =>
      guardRepoWrite('session', 'updateMessageContent', () async {
        await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
            .write(MessagesCompanion(content: Value(content)));
      });

  /// ADR-0011：把「该回复可能不完整」（流式未见 `[DONE]`）落库，跨重启保留。
  /// 只置标记位，**不动** content —— 与 ADR-0010 的「只影响展示」一致。
  Future<void> markMessageTruncated(String messageId) =>
      guardRepoWrite('session', 'markMessageTruncated', () async {
        await (_db.update(_db.messages)..where((t) => t.id.equals(messageId)))
            .write(const MessagesCompanion(truncated: Value(1)));
      });

  /// 列出会话所有消息（按 timestamp ASC）
  /// 复刻 listMessages(sessionId)
  /// 注：RN 真源为 `ORDER BY timestamp, id`，但 id 为随机 UUID v4（无时间前缀），
  /// 同秒多条时 id 次级排序产生随机顺序，反而不如仅按 timestamp（SQLite 按插入行序
  /// 返回更可预期）。真实场景 user/assistant 消息跨秒（LLM 响应延迟），timestamp
  /// 排序已足够——保持 Flutter 原实现，不模仿 RN 的随机次级排序（批次 46 审计结论）。
  /// ADR-C84：按 id 读取单条消息（发送后立即上屏用）。
  Future<Message?> getMessage(String id) async {
    return (_db.select(
      _db.messages,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<List<Message>> listMessages(String sessionId) async {
    return (_db.select(_db.messages)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm(expression: t.timestamp)]))
        .get();
  }

  /// 删除消息
  /// 复刻 deleteMessage(sessionId, messageId)
  Future<void> deleteMessage(String sessionId, String messageId) =>
      guardRepoWrite('session', 'deleteMessage', () async {
        await (_db.delete(_db.messages)..where(
              (t) => t.sessionId.equals(sessionId) & t.id.equals(messageId),
            ))
            .go();
      });

  /// 删除单个会话（批次73：会话可清理，对齐抽屉长按删除入口）
  ///
  /// 依赖外键 ON DELETE CASCADE（messages/diagnosis_results/teaching_state/
  /// active_problem/session_reference/teacher_suggestion/editor_observation
  /// 自动级联；sessions.manuscriptId/chapterId 为 SET NULL 自动置空）。
  /// 手动清理两类无级联数据：
  ///   - student_model：按 sessionId 存储，会话删除后该行成死数据；且其
  ///     session_id 列 NOT NULL + FK SET NULL 会违反约束，故显式删行
  ///   - app_state：无外键，清理 eval_round:/eval_report: 孤儿键
  ///     （对齐 deleteOrphanSessions 的批次5 5.4 处理）
  Future<void> deleteSession(String sessionId) =>
      guardRepoWrite('session', 'deleteSession', () async {
        await _db.transaction(() async {
          await (_db.delete(
            _db.studentModels,
          )..where((t) => t.sessionId.equals(sessionId))).go();
          await (_db.delete(
            _db.appStates,
          )..where((t) => t.key.like('eval_report:$sessionId:%'))).go();
          await (_db.delete(
            _db.appStates,
          )..where((t) => t.key.equals('eval_round:$sessionId'))).go();
          await (_db.delete(
            _db.sessions,
          )..where((t) => t.id.equals(sessionId))).go();
        });
      });

  /// v30：切换会话置顶（会话列表按 pinned DESC, updatedAt DESC 排序）
  Future<void> setPinned(String sessionId, bool pinned) =>
      guardRepoWrite('session', 'setPinned', () async {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(pinned: Value(pinned ? 1 : 0)));
      });

  /// 重命名会话标题（复用 sessions.title，默认「新建会话」）
  Future<void> renameSession(String sessionId, String title) =>
      guardRepoWrite('session', 'renameSession', () async {
        await (_db.update(_db.sessions)..where((t) => t.id.equals(sessionId)))
            .write(SessionsCompanion(title: Value(title)));
      });

  /// 清除缓存：删除没有任何消息的孤儿会话
  ///
  /// 复刻 RN settings.tsx handleClearCache 的 SQL：
  /// DELETE FROM chat_sessions WHERE id NOT IN (SELECT DISTINCT session_id FROM messages)
  /// 依赖外键 ON DELETE CASCADE（messages/diagnosis_results/session_reference 等
  /// 自动级联清理）。student_model 的 session_id 为 NOT NULL + FK SET NULL，
  /// 删除会话会触发 NOT NULL 违反，故事务内先显式删 studentModels（同 deleteSession）。
  /// 返回删除的会话数。
  /// 批次5（5.4）：会话删除事务内同步清理 app_state 孤儿 KV
  /// （eval_round:/eval_report: 前缀键，app_state 无外键不级联）。
  Future<int> deleteOrphanSessions() => guardRepoWrite(
    'session',
    'deleteOrphanSessions',
    () async {
      final sessions = await _db.select(_db.sessions).get();
      var deleted = 0;
      for (final s in sessions) {
        final msgCount = await (_db.select(
          _db.messages,
        )..where((t) => t.sessionId.equals(s.id))).get().then((l) => l.length);
        if (msgCount == 0) {
          await _db.transaction(() async {
            await (_db.delete(
              _db.studentModels,
            )..where((t) => t.sessionId.equals(s.id))).go();
            await (_db.delete(
              _db.sessions,
            )..where((t) => t.id.equals(s.id))).go();
            await (_db.delete(
              _db.appStates,
            )..where((t) => t.key.like('eval_report:${s.id}:%'))).go();
            await (_db.delete(
              _db.appStates,
            )..where((t) => t.key.equals('eval_round:${s.id}'))).go();
          });
          deleted++;
        }
      }
      return deleted;
    },
  );
}

/// 会话 + 教学阶段联合查询结果
/// 复刻原项目 SessionWithPhase 类型
class SessionWithPhase {
  final SessionRow session;
  final String? currentPhase;
  SessionWithPhase({required this.session, this.currentPhase});
}
