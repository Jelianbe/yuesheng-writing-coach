// ─────────────────────────────────────────────────────────────
// fact_persist_modality_e2e_test — T-20261219-18 / ADR-0025（报批稿 R-8）
//
// 端到端落库保真（ADR F-3）：AI 协议块带 modality/speaker →
// applyFactExtractionFromContent → 读回 DB，层信息不得在落库瞬间被抹平。
// 只有这条能抓「_asAiPending 漏透传」：类型/解析/判据夹具都直接造对象，
// 绕过了落库路径。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late String sessionId;
  late String manuscriptId;
  late String chapterId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    sessionId = await sessionRepo.createBlankSession();

    final msRepo = ManuscriptRepository(db);
    final chRepo = ChapterRepository(db);
    manuscriptId = await msRepo.createManuscript(title: '锚点稿', genre: '小说');
    chapterId = await chRepo.createChapter(
      manuscriptId,
      title: '第五章',
      content: '阿禾摇摇头，说自己没死。',
    );
  });

  tearDown(() async => db.close());

  DiagnosisCommitter buildCommitter() => DiagnosisCommitter(
    sessionRepo: sessionRepo,
    stateRepo: TeachingStateRepository(db),
    diagnosisRepo: DiagnosisRepository(db),
    studentModelRepo: StudentModelRepository(db),
    referenceRepo: ReferenceRepository(db),
    chapterRepo: ChapterRepository(db),
    db: db,
    characterFactRepo: CharacterFactRepository(db),
  );

  test('R-8 台词层断言落库后 modality/speaker 保真，status=pending', () async {
    final refRepo = ReferenceRepository(db);
    await refRepo.addReference(
      sessionId,
      'chapter',
      chapterId,
      isPrimary: true,
    );

    final body =
        '[YS_FACT]{"characters":[{"name":"阿禾","assertions":['
        '{"attribute":"生死","value":"没死","chapter":5,'
        '"modality":"speech","speaker":"阿禾",'
        '"evidence":"他摇摇头说自己没死"}]}]}[/YS_FACT]';

    final result = await buildCommitter().applyFactExtractionFromContent(
      sessionId: sessionId,
      fullContent: body,
    );
    expect(result.count, 1, reason: '一条台词断言应落库');

    final row = await CharacterFactRepository(
      db,
    ).getCharacter(manuscriptId, '阿禾');
    expect(row, isNotNull);
    final assertions = CharacterFactRepository.parseAssertions(row!.assertions);
    final claim = assertions.singleWhere((a) => a.attribute == '生死');

    expect(claim.modality, 'speech', reason: '落库不得把台词抹平成 narrator');
    expect(claim.speaker, '阿禾');
    expect(claim.status, 'pending', reason: 'AI 抽取未经裁决不得直接成为事实');
  });
}
