// ─────────────────────────────────────────────────────────────
// diagnosis_read_prefetch_test — 会话诊断坐标解析（boundChapterTargetFor）
//
// 2026-12-27 舰长盲点轮新建：这个函数此前**零用例**，而它是「诊断落在哪一章」
// 的唯一解析口（跨章台账分母、别章正文、摘要卡跨章行全从它取坐标）。
// 守卫三件事：
//   1. 会话绑章 > 主引用（旧口径不变）；
//   2. 主引用是**书**（@整本书 / 书级会话）时，稿件 id 必须接住（本轮修的 bug）；
//   3. 没有当前章 ⇒ 别章正文给 null，不把本章正文混进别章集合。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_read_prefetch.dart';

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late ChapterRepository chapterRepo;
  late ReferenceRepository refRepo;
  late ManuscriptRepository msRepo;
  late String manuscriptId;
  late String ch1;
  late String ch2;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    chapterRepo = ChapterRepository(db);
    refRepo = ReferenceRepository(db);
    msRepo = ManuscriptRepository(db);

    manuscriptId = await msRepo.createManuscript(title: '盲点测试稿');
    ch1 = await chapterRepo.createChapter(
      manuscriptId,
      title: '第一章',
      content: '第一章正文。',
      sortOrder: 0,
    );
    ch2 = await chapterRepo.createChapter(
      manuscriptId,
      title: '第二章',
      content: '第二章正文。',
      sortOrder: 1,
    );
  });

  tearDown(() async => db.close());

  Future<({String? chapterId, String? manuscriptId})> resolve(
    String sessionId,
  ) => boundChapterTargetFor(
    sessionRepo: sessionRepo,
    chapterRepo: chapterRepo,
    referenceRepo: refRepo,
    sessionId: sessionId,
  );

  group('boundChapterTargetFor', () {
    test('会话绑了章 ⇒ 以会话为准（主引用是什么都不影响）', () async {
      final sid = await sessionRepo.getOrCreateSessionForManuscript(
        manuscriptId,
        chapterId: ch2,
      );
      final t = await resolve(sid);
      expect(t.chapterId, ch2);
      expect(t.manuscriptId, manuscriptId);
    });

    test('无会话章、主引用是章节 ⇒ 章节 + 所属稿件', () async {
      final sid = await sessionRepo.createBlankSession(title: '章节引用会话');
      await refRepo.addReference(sid, 'chapter', ch1, isPrimary: true);
      final t = await resolve(sid);
      expect(t.chapterId, ch1);
      expect(t.manuscriptId, manuscriptId);
    });

    test('无会话章、主引用是整本书 ⇒ 稿件 id 接住，章节仍 null', () async {
      final sid = await sessionRepo.createBlankSession(title: '书级会话');
      await refRepo.addReference(
        sid,
        'manuscript',
        manuscriptId,
        isPrimary: true,
      );
      final t = await resolve(sid);
      expect(
        t.manuscriptId,
        manuscriptId,
        reason: '书作主引用时稿件 id 就在 refId 上，丢掉它跨章判据会整片失效',
      );
      expect(t.chapterId, isNull, reason: '没有诊断章就不能编一个出来');
    });

    test('无会话章、无引用 ⇒ 双 null（调用方按无数据降级）', () async {
      final sid = await sessionRepo.createBlankSession(title: '空会话');
      final t = await resolve(sid);
      expect(t.chapterId, isNull);
      expect(t.manuscriptId, isNull);
    });

    test('会话绑稿件但无 session_reference 行 ⇒ 回退 manuscript_id 起整本诊断', () async {
      // 外发级硬伤回归：真实新用户首启 @整本书挂会话后，sessions.manuscript_id 已设、
      // 但引用行可能缺失；此前 boundChapterTargetFor 直接返回双 null，范围诊断被普通
      // 聊天接住。兜底：无主引用时回退会话绑定稿件，章节范围交 launcher 按全书 1..N。
      final sid = await sessionRepo.createBlankSession(title: '书级会话无引用');
      await (db.update(db.sessions)..where((t) => t.id.equals(sid))).write(
        SessionsCompanion(manuscriptId: Value(manuscriptId)),
      );
      final t = await resolve(sid);
      expect(
        t.manuscriptId,
        manuscriptId,
        reason: '缺引用行也应回退到 sessions.manuscript_id，否则整本书诊断进不去',
      );
      expect(t.chapterId, isNull, reason: '没有诊断章就不能编一个出来');
    });

    // 注：`ref_type` 受 DB CHECK 限三种（manuscript/chapter/file），file 引用需先
    // 有附属文件行（外键），此处不造假行；「主引用是 file ⇒ 双 null」这条分支
    // 留给 integration 层，不在本文件硬凑夹具。
  });

  group('otherChaptersTextFor', () {
    Future<List<String>?> others(String sessionId) => otherChaptersTextFor(
      sessionRepo: sessionRepo,
      chapterRepo: chapterRepo,
      referenceRepo: refRepo,
      sessionId: sessionId,
    );

    test('章节主引用 ⇒ 列出别章正文（不含本章）', () async {
      final sid = await sessionRepo.createBlankSession(title: '章节引用会话');
      await refRepo.addReference(sid, 'chapter', ch1, isPrimary: true);
      expect(await others(sid), ['第二章正文。']);
    });

    test('书主引用（无当前章）⇒ null，不把全部章节当「别章」', () async {
      final sid = await sessionRepo.createBlankSession(title: '书级会话');
      await refRepo.addReference(
        sid,
        'manuscript',
        manuscriptId,
        isPrimary: true,
      );
      expect(
        await others(sid),
        isNull,
        reason: '没有当前章时列出全书，本章正文会被当成别章引用，引文必错章',
      );
    });
  });
}
