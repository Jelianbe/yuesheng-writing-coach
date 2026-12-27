// ─────────────────────────────────────────────────────────────
// cross_chapter_ledger_reader_test — 跨章台账读侧（真 DB 往返）
//
// 用的是真 SQL + 真 repository 写入路径（`commitDiagnosis`），不是 mock：
// 造一本 3 章的书、3 个会话、3 轮诊断（同章一轮跑两次），断言读侧
//   · 只认 target_ref_type='chapter' 且 status!='replaced' 的行；
//   · 旧章行（replaced）不进分母；
//   · 同章多轮只算一章。
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/chapter_number.dart' show buildChapterNoMap;
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_input.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/character_identity.dart'
    show detectConflictsForFacts;
import 'package:writingcoach/services/cross_chapter_ledger_reader.dart';
import 'package:writingcoach/types/character_types.dart';

void main() {
  group('readCrossChapterLedger（真 DB 往返）', () {
    late AppDatabase db;
    late DiagnosisRepository diagRepo;
    late SessionRepository sessionRepo;
    late ChapterRepository chapterRepo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      diagRepo = DiagnosisRepository(db);
      sessionRepo = SessionRepository(db);
      chapterRepo = ChapterRepository(db);
    });

    tearDown(() => db.close());

    Future<String> manuscriptAndChapter(int order, String title) async {
      // 先建稿件（首次调用后复用）；chapter 走同一条 createChapter 路径。
      final ms = await db
          .customSelect("SELECT id FROM manuscripts LIMIT 1")
          .getSingleOrNull();
      final manuscriptId =
          (ms?.data['id'] as String?) ?? await _createManuscript(db);
      return chapterRepo.createChapter(
        manuscriptId,
        title: title,
        content: '$title 正文',
        sortOrder: order,
      );
    }

    test('3 章各一轮 ⇒ 同一症候进 structural，分母=3', () async {
      final c1 = await manuscriptAndChapter(1, '第一章');
      final c2 = await manuscriptAndChapter(2, '第二章');
      final c3 = await manuscriptAndChapter(3, '第三章');

      for (final entry in [
        (cid: c1, ids: ['P028', 'P007']),
        (cid: c2, ids: ['P028']),
        (cid: c3, ids: ['P028', 'P002']),
      ]) {
        final sid = await sessionRepo.createBlankSession();
        await diagRepo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'msg-${entry.cid}',
            syndromes: [
              for (final id in entry.ids)
                {'syndrome_id': id, 'name': id, 'severity': 'L2'},
            ],
            suggestedActions: const [],
            confidence: 0.6,
            targetRefType: 'chapter',
            targetRefId: entry.cid,
          ),
        );
      }

      final ledger = await readCrossChapterLedger(
        db: db,
        manuscriptId: await _manuscriptIdOf(db, c1),
      );
      expect(ledger, isNotNull);
      expect(ledger!.enoughChapters, isTrue);
      expect(ledger.diagnosedChapterCount, 3);
      expect(ledger.structural.map((s) => s.syndromeId), ['P028']);
      expect(ledger.recurring.map((s) => s.syndromeId), ['P028']);
      expect(ledger.oneOff.map((s) => s.syndromeId).toList()..sort(), [
        'P002',
        'P007',
      ]);
    });

    test('同章两轮 ⇒ 只算一章；旧轮 replaced 不进分母，最新轮按没报算', () async {
      final c1 = await manuscriptAndChapter(1, '第一章');
      final c2 = await manuscriptAndChapter(2, '第二章');
      final manuscriptId = await _manuscriptIdOf(db, c1);
      final sid1 = await sessionRepo.createBlankSession();
      final sid2 = await sessionRepo.createBlankSession();

      // 直接造行（要比 commit 路径更精确地控 status 与 timestamp）：
      // c1 旧轮 P028（replaced）、c1 最新轮空、c2 一轮 P028。
      Future<void> insert({
        required String id,
        required String sid,
        required String cid,
        required String syndromes,
        required int ts,
        String status = 'confirmed',
      }) => db.customInsert(
        'INSERT INTO diagnosis_results '
        '(id, session_id, message_id, syndromes, suggested_actions, confidence, '
        'target_ref_type, target_ref_id, timestamp, status) '
        "VALUES (?, ?, ?, ?, '[]', 0.5, 'chapter', ?, ?, ?)",
        variables: [
          Variable.withString(id),
          Variable.withString(sid),
          Variable.withString('m-$id'),
          Variable.withString(syndromes),
          Variable.withString(cid),
          Variable.withInt(ts),
          Variable.withString(status),
        ],
      );

      await insert(
        id: 'c1-old',
        sid: sid1,
        cid: c1,
        syndromes: '[{"syndrome_id":"P028"}]',
        ts: 100,
        status: 'replaced',
      );
      await insert(id: 'c1-new', sid: sid1, cid: c1, syndromes: '[]', ts: 200);
      await insert(
        id: 'c2-run',
        sid: sid2,
        cid: c2,
        syndromes: '[{"syndrome_id":"P028"}]',
        ts: 300,
      );

      final ledger = await readCrossChapterLedger(
        db: db,
        manuscriptId: manuscriptId,
      );
      expect(ledger!.diagnosedChapterCount, 2);
      // 第一章最新一轮是空轮 ⇒ P028 只落在第二章 ⇒ 不构成反复
      expect(ledger.recurring, isEmpty);
      expect(ledger.oneOff.single.syndromeId, 'P028');
      expect(ledger.oneOff.single.chapterOrders, [2]);
    });

    test('没有诊断行 ⇒ null（不得当成「这本书没问题」）', () async {
      await manuscriptAndChapter(1, '第一章');
      final first = await db
          .customSelect("SELECT id FROM chapters LIMIT 1")
          .getSingleOrNull();
      final ledger = await readCrossChapterLedger(
        db: db,
        manuscriptId: await _manuscriptIdOf(db, first!.data['id'] as String),
      );
      expect(ledger, isNull);
    });

    test('manuscriptId 空白 ⇒ null，不查库不抛', () async {
      expect(await readCrossChapterLedger(db: db, manuscriptId: '   '), isNull);
    });

    test('syndromes JSON 坏 ⇒ 该轮当空轮，不崩', () async {
      final c1 = await manuscriptAndChapter(1, '第一章');
      final c2 = await manuscriptAndChapter(2, '第二章');
      final manuscriptId = await _manuscriptIdOf(db, c1);
      for (final cid in [c1, c2]) {
        final sid = await sessionRepo.createBlankSession();
        await db.customInsert(
          'INSERT INTO diagnosis_results '
          '(id, session_id, message_id, syndromes, suggested_actions, confidence, '
          'target_ref_type, target_ref_id, timestamp) '
          "VALUES (?, ?, ?, 'not-json', '[]', 0.5, 'chapter', ?, 1)",
          variables: [
            Variable.withString('r-$cid'),
            Variable.withString(sid),
            Variable.withString('m-$cid'),
            Variable.withString(cid),
          ],
        );
      }
      final ledger = await readCrossChapterLedger(
        db: db,
        manuscriptId: manuscriptId,
      );
      expect(ledger, isNotNull);
      expect(ledger!.isEmpty, isTrue);
      expect(ledger.diagnosedChapterCount, 2);
    });

    // 2026-12-26 真机撞到的坑：首版把 `sort_order` 直接当章号 ⇒ 屏上写
    // 「第 0、1、2 章」。`sort_order` 是 0 基身份键（ADR-C95），展示号只能取自
    // 「章节当前列表的序位 + 1」，且**禁止** `+1` 兜底（删过首章的稿会错）。
    group('章号取展示号（ADR-C95）', () {
      Future<String> freshManuscript() => _createManuscript(db, '章号口径稿');

      Future<String> addChapter(String ms, String title) =>
          chapterRepo.createChapter(ms, title: title, content: '$title 正文');

      Future<void> commit(String cid, List<String> ids) async {
        final sid = await sessionRepo.createBlankSession();
        await diagRepo.commitDiagnosis(
          DiagnosisInput(
            sessionId: sid,
            messageId: 'msg-$cid',
            syndromes: [
              for (final id in ids)
                {'syndrome_id': id, 'name': id, 'severity': 'L2'},
            ],
            suggestedActions: const [],
            confidence: 0.6,
            targetRefType: 'chapter',
            targetRefId: cid,
          ),
        );
      }

      test('默认建章（sort_order 从 0 起）⇒ 章号 1,2,3，不出现「第 0 章」', () async {
        final ms = await freshManuscript();
        final c1 = await addChapter(ms, '第一章');
        final c2 = await addChapter(ms, '第二章');
        final c3 = await addChapter(ms, '第三章');
        for (final cid in [c1, c2, c3]) {
          await commit(cid, ['P028']);
        }

        final ledger = await readCrossChapterLedger(db: db, manuscriptId: ms);
        expect(ledger, isNotNull);
        expect(ledger!.recurring.single.chapterOrders, [1, 2, 3]);
        expect(
          ledger.recurring.single.describe(ledger.diagnosedChapterCount),
          'P028 出现在第 1、2、3 章（3/3 章）',
        );
      });

      test('删过首章 ⇒ 按现列表序位重排（不是 sort_order+1），已删章不回表', () async {
        final ms = await freshManuscript();
        final c1 = await addChapter(ms, '第一章');
        final c2 = await addChapter(ms, '第二章');
        final c3 = await addChapter(ms, '第三章');
        for (final cid in [c1, c2, c3]) {
          await commit(cid, ['P028']);
        }
        await chapterRepo.softDeleteChapter(c1);

        final ledger = await readCrossChapterLedger(db: db, manuscriptId: ms);
        expect(ledger, isNotNull);
        expect(ledger!.diagnosedChapterCount, 2, reason: '回收站章不进分母');
        expect(
          ledger.recurring.single.chapterOrders,
          [1, 2],
          reason: '现列表里 c2 是第 1 章、c3 是第 2 章；按 sort_order 会是 2、3',
        );
      });
    });
    // 第 2 件（人物跨章一致性）：读侧真 DB 往返 —— 只认 chapterSortOrder 身份，
    // 章号出展示号；同值 / 单章 / 无身份 一律不出条目。
    group('readCrossChapterCharacterAudit（真 DB 往返）', () {
      Future<String> freshManuscript() => _createManuscript(db, '人物断稿');

      Future<String> addChapter(String ms, String title) =>
          chapterRepo.createChapter(ms, title: title, content: '$title 正文');

      Future<void> addCharacter(
        String ms,
        String name,
        List<CharacterAssertion> assertions,
      ) async {
        final facts = CharacterFactRepository(db);
        await facts.upsertCharacter(
          manuscriptId: ms,
          name: name,
          firstSeenChapter: 1,
          assertions: assertions,
        );
      }

      CharacterAssertion age(int? sortOrder, String value) =>
          CharacterAssertion(
            attribute: '年龄',
            value: value,
            chapterSortOrder: sortOrder,
            timestamp: 1000 + (sortOrder ?? 0),
          );

      test('两章不同值 ⇒ 一条，章号是展示号', () async {
        final ms = await freshManuscript();
        await addChapter(ms, '第一章');
        await addChapter(ms, '第二章');
        await addChapter(ms, '第三章');
        await addCharacter(ms, '黑山羊', [age(0, '17'), age(2, '19')]);

        final audit = await readCrossChapterCharacterAudit(
          db: db,
          manuscriptId: ms,
        );
        expect(audit, isNotNull);
        expect(audit!.totalChapters, 3);
        expect(
          audit.shifts.single.describe(audit.totalChapters),
          '黑山羊 的年龄：第 1 章写「17」、第 3 章写「19」（2/3 章）',
        );
      });

      test('同值 / 无身份 / 单章 ⇒ null（不猜章号、不造冲突）', () async {
        final ms = await freshManuscript();
        await addChapter(ms, '第一章');
        await addChapter(ms, '第二章');
        await addCharacter(ms, '甲', [age(0, '17'), age(1, '17')]);
        await addCharacter(ms, '乙', [age(null, '20'), age(0, '21')]);
        await addCharacter(ms, '丙', [age(1, '30'), age(null, '31')]);

        expect(
          await readCrossChapterCharacterAudit(db: db, manuscriptId: ms),
          isNull,
        );
      });

      test('只有一章 ⇒ 不读也不行（分母不足）', () async {
        final ms = await freshManuscript();
        await addChapter(ms, '唯一章');
        await addCharacter(ms, '甲', [age(0, '17'), age(1, '19')]);
        expect(
          await readCrossChapterCharacterAudit(db: db, manuscriptId: ms),
          isNull,
        );
      });
    });

    // 2026-12-27：F05 冲突段的章号口径（prompt 侧唯一能落证据的地方——
    // 「诊断本章」按钮不带 `kDiagnosisRequestMarker`，注入器整段跳过，屏上验不到）。
    // 这里走真 DB：章节表 → buildChapterNoMap → 检测器，描述必须是展示号。
    group('F05 章号口径（真 DB：章节表 → 章号表 → 描述）', () {
      Future<String> msWithChapters(List<String> titles) async {
        final ms = await _createManuscript(db, '章号口径稿');
        for (final t in titles) {
          await ChapterRepository(
            db,
          ).createChapter(ms, title: t, content: '$t 正文');
        }
        return ms;
      }

      CharacterAssertion at(int sortOrder, String value) => CharacterAssertion(
        attribute: '年龄',
        value: value,
        chapterSortOrder: sortOrder,
        timestamp: 100 + sortOrder,
      );

      test('三章书：sortOrder 0/2 ⇒ 说「第1章」「第3章」，不是 0/2 也不是 +1', () async {
        final ms = await msWithChapters(['第一章', '第二章', '第三章']);
        final facts = await CharacterFactRepository(db).listCharacters(ms);
        await CharacterFactRepository(db).upsertCharacter(
          manuscriptId: ms,
          name: '黑山羊',
          firstSeenChapter: 1,
          assertions: [at(0, '17'), at(2, '19')],
        );
        final noMap = buildChapterNoMap(
          await ChapterRepository(db).listChapters(ms),
        );
        final out = detectConflictsForFacts(
          facts.isEmpty
              ? await CharacterFactRepository(db).listCharacters(ms)
              : facts,
          chapterNoMap: noMap,
        );
        expect(out, hasLength(1));
        expect(out.single.description, '第1章「17」→ 第3章「19」');
      });

      test(
        '删过首章：现列表第 1、2 章是 sortOrder 1、2 ⇒ 说第1章/第2章（不回落 chapter 列）',
        () async {
          final ms = await msWithChapters(['第一章', '第二章', '第三章']);
          // 删首章（建稿后删，sortOrder 保留 0 基身份，列表序位重排为 1、2）
          final first = (await ChapterRepository(db).listChapters(ms)).first;
          await ChapterRepository(db).deleteChapter(first.id);
          await CharacterFactRepository(db).upsertCharacter(
            manuscriptId: ms,
            name: '黑山羊',
            firstSeenChapter: 1,
            assertions: [at(1, '17'), at(2, '19')],
          );
          final noMap = buildChapterNoMap(
            await ChapterRepository(db).listChapters(ms),
          );
          final out = detectConflictsForFacts(
            await CharacterFactRepository(db).listCharacters(ms),
            chapterNoMap: noMap,
          );
          expect(out, hasLength(1));
          expect(out.single.description, '第1章「17」→ 第2章「19」');
        },
      );
    });
  });
}

Future<String> _createManuscript(AppDatabase db, [String title = '测试稿']) async {
  final id = 'ms-test-${DateTime.now().microsecondsSinceEpoch}';
  await db.customInsert(
    'INSERT INTO manuscripts (id, title) VALUES (?, ?)',
    variables: [Variable.withString(id), Variable.withString(title)],
  );
  return id;
}

Future<String> _manuscriptIdOf(AppDatabase db, String chapterId) async {
  final row = await db
      .customSelect(
        'SELECT manuscript_id FROM chapters WHERE id = ?',
        variables: [Variable.withString(chapterId)],
      )
      .getSingle();
  return row.data['manuscript_id'] as String;
}
