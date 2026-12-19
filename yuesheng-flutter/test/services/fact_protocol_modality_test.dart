// ─────────────────────────────────────────────────────────────
// fact_protocol_modality_test — T-20261219-18 / ADR-0025（报批稿 R-1）
//
// 抽取 prompt 落位：buildFactProtocolContext() 输出
//   · 模板含 "modality":"narrator|speech|thought" 与 "speaker":"说话人名…"；
//   · 规则段含 "- modality：" 与 "- speaker："；
//   · 旧锚 `## 时序知识图谱事实沉淀（输出顺序约束）` 与 `[YS_FACT]` 仍在
//     （防改正文时把骨架一起动掉）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/reference_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';

void main() {
  late AppDatabase db;
  late DiagnosisCommitter committer;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final sessionRepo = SessionRepository(db);
    committer = DiagnosisCommitter(
      sessionRepo: sessionRepo,
      stateRepo: TeachingStateRepository(db),
      diagnosisRepo: DiagnosisRepository(db),
      studentModelRepo: StudentModelRepository(db),
      referenceRepo: ReferenceRepository(db),
      chapterRepo: ChapterRepository(db),
      db: db,
      characterFactRepo: CharacterFactRepository(db),
    );
  });

  tearDown(() async => db.close());

  test('R-1 模板两键 + 规则段落位，旧锚保留', () {
    final ctx = committer.buildFactProtocolContext();

    // 模板 JSON 示例行两键
    expect(ctx, contains('"modality":"narrator|speech|thought"'));
    expect(ctx, contains('"speaker":"说话人名（narrator 时省略）"'));

    // 规则段两行
    expect(ctx, contains('- modality：'));
    expect(ctx, contains('- speaker：'));
    expect(ctx, contains('台词与内心只进 speech/thought 并填 speaker'));

    // 既有骨架锚点（零漂移）
    expect(ctx, contains('## 时序知识图谱事实沉淀（输出顺序约束）'));
    expect(ctx, contains('[YS_FACT]'));
  });
}
