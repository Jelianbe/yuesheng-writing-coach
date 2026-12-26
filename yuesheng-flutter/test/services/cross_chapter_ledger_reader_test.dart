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
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_input.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/cross_chapter_ledger_reader.dart';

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
  });
}

Future<String> _createManuscript(AppDatabase db) async {
  final id = 'ms-test-1';
  await db.customInsert(
    'INSERT INTO manuscripts (id, title) VALUES (?, ?)',
    variables: [Variable.withString(id), Variable.withString('测试稿')],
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
