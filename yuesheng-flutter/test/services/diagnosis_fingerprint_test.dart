// ─────────────────────────────────────────────────────────────
// diagnosis_fingerprint_test — 同指纹归组（v52 六列 + 归组读数）
//
// 口径（W-18 那套读数的产品化）：同键 = 同章正文 + 同提示词版本 + 同判据版本
// (+ 模型 / 温度档，拿不到就 unknown)。组内算「交集 stable」与「只出现一次
// oneOff」，并把 legacy（v52 前无键历史行）单独成组。
//
// 最后一组是真 DB 往返：commit 两轮同一指纹的诊断 → listDiagnosisRuns 读回
// → groupDiagnoses 归组。2026-12-12 replace 口径下同章两轮只留本轮一行，
// 端到端证据钉的是六列写/读回往返（纯函数 stable/oneOff 见上方 group 用例）。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/agent_skills.dart'
    show kEditorObservationSkillContent;
import 'package:writingcoach/services/diagnosis_fingerprint.dart';
import 'package:writingcoach/services/diagnosis_run_store.dart';

void main() {
  group('buildDiagnosisFingerprint（键的构造）', () {
    test('同一章正文 ⇒ 同键（可归组）', () {
      final a = buildDiagnosisFingerprint(chapterText: '第一章正文……');
      final b = buildDiagnosisFingerprint(chapterText: '  第一章正文……  ');
      expect(a.key, b.key);
    });

    test('章正文不同 ⇒ 不同键（输入变了就不是同一次测量）', () {
      final a = buildDiagnosisFingerprint(chapterText: '第一章正文');
      final b = buildDiagnosisFingerprint(chapterText: '第二章正文');
      expect(a.key, isNot(b.key));
      expect(a.chapterHash, isNot(b.chapterHash));
    });

    test('没给正文 ⇒ no_chapter（不与有正文的同一章混并）', () {
      final a = buildDiagnosisFingerprint(chapterText: null);
      expect(a.chapterHash, 'no_chapter');
      expect(
        buildDiagnosisFingerprint(chapterText: '  ').chapterHash,
        'no_chapter',
      );
    });

    test('promptVersion 由钉值算出（改 prompt 必改版本）', () {
      final fp = buildDiagnosisFingerprint(chapterText: 'x');
      expect(fp.promptVersion, shortHashOf(kEditorObservationSkillContent));
      expect(
        fp.promptVersion,
        isNot(shortHashOf('$kEditorObservationSkillContent ')),
        reason: '提示词内容变一个字，版本必须变',
      );
    });

    test('model / temperature 拿不到 ⇒ 不写假值，attributionComplete=false', () {
      final fp = buildDiagnosisFingerprint(chapterText: 'x');
      expect(fp.modelId, isNull);
      expect(fp.temperatureTier, isNull);
      expect(fp.attributionComplete, isFalse);
      expect(fp.key, contains('unknown'));
      final full = buildDiagnosisFingerprint(
        chapterText: 'x',
        modelId: 'deepseek-chat',
        temperatureTier: 'standard',
      );
      expect(full.attributionComplete, isTrue);
      expect(full.key, isNot(fp.key));
    });
  });

  group('groupDiagnoses（归组读数）', () {
    final fp = buildDiagnosisFingerprint(
      chapterText: '同一章',
      modelId: 'deepseek-chat',
      temperatureTier: 'standard',
    );

    List<DiagnosisRun> runsOf(List<Set<String>> sets, {String tag = 'm'}) => [
      for (var i = 0; i < sets.length; i++)
        DiagnosisRun(
          messageId: '$tag$i',
          timestamp: i,
          syndromeIds: sets[i],
          fingerprint: fp,
        ),
    ];

    test('两轮交集 = stable，只出现一次 = oneOff（W-18 读数的形状）', () {
      final groups = groupDiagnoses(
        runsOf([
          {'S001', 'S002', 'S003'},
          {'S001', 'S002', 'S004'},
        ]),
      );
      expect(groups.length, 1);
      expect(groups.first.runCount, 2);
      expect(groups.first.stable, {'S001', 'S002'});
      expect(groups.first.oneOff, {'S003', 'S004'});
      expect(groups.first.union, {'S001', 'S002', 'S003', 'S004'});
    });

    test('空轮也算一轮（丢掉空轮会让交集虚高）', () {
      final groups = groupDiagnoses(
        runsOf([
          {'S001'},
          <String>{},
        ]),
      );
      expect(groups.first.stable, isEmpty);
      expect(groups.first.runCount, 2);
    });

    test('legacy（v52 前无键历史行）单独成组，不与有键轮混并', () {
      final groups = groupDiagnoses([
        DiagnosisRun(messageId: 'legacy1', timestamp: 0, syndromeIds: {'S001'}),
        ...runsOf([
          {'S001'},
        ]),
      ]);
      expect(groups.length, 2);
      final legacy = groups.firstWhere((g) => g.key == 'legacy');
      expect(legacy.runCount, 1);
      expect(legacy.attributionComplete, isFalse);
    });

    test('不同键不并组；按轮次多的组排在前面', () {
      final other = buildDiagnosisFingerprint(chapterText: '另一章');
      final groups = groupDiagnoses([
        DiagnosisRun(
          messageId: 'a',
          timestamp: 0,
          syndromeIds: {'S001'},
          fingerprint: other,
        ),
        ...runsOf([
          {'S001'},
          {'S002'},
        ]),
      ]);
      expect(groups.length, 2);
      expect(groups.first.runCount, 2);
      expect(groups.last.runCount, 1);
    });
  });

  group('v52 写入/读回（真 DB 往返）', () {
    late AppDatabase db;
    late DiagnosisRepository repo;
    late SessionRepository sessionRepo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = DiagnosisRepository(db);
      sessionRepo = SessionRepository(db);
    });

    tearDown(() => db.close());

    test('两轮同指纹诊断 ⇒ 落库六列有值 ⇒ 读回归组（replace 后只留本轮一行）', () async {
      final sid = await sessionRepo.createBlankSession();
      final fp = buildDiagnosisFingerprint(
        chapterText: '雨天，主角推门进了茶楼。',
        modelId: 'deepseek-chat',
        temperatureTier: 'standard',
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-1',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '甲', 'severity': 'L2'},
            {'syndrome_id': 'S002', 'name': '乙', 'severity': 'L1'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: fp,
        ),
      );
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-2',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '甲', 'severity': 'L2'},
            {'syndrome_id': 'S003', 'name': '丙', 'severity': 'L1'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
          fingerprint: fp,
        ),
      );

      final runs = diagnosisRunsFrom(await repo.listDiagnosisHistory(sid));
      // 2026-12-12 replace 口径：同章两轮只留本轮一行（旧 confirmed 行事务内删除）。
      expect(runs.length, 1, reason: 'replace：同章连跑不累加，只留本轮一行');
      expect(runs.every((r) => r.fingerprint != null), isTrue);
      expect(runs.single.fingerprint!.chapterHash, fp.chapterHash);
      expect(runs.single.fingerprint!.modelId, 'deepseek-chat');

      final groups = groupDiagnoses(runs);
      expect(groups.length, 1);
      expect(groups.first.runCount, 1);
      expect(groups.first.attributionComplete, isTrue);
    });

    test('不给指纹 ⇒ 六列 NULL ⇒ 读回 fingerprint=null（legacy）', () async {
      final sid = await sessionRepo.createBlankSession();
      await repo.commitDiagnosis(
        DiagnosisInput(
          sessionId: sid,
          messageId: 'msg-legacy',
          syndromes: [
            {'syndrome_id': 'S001', 'name': '甲', 'severity': 'L2'},
          ],
          suggestedActions: const [],
          confidence: 0.8,
        ),
      );
      final runs = diagnosisRunsFrom(await repo.listDiagnosisHistory(sid));
      expect(runs.single.fingerprint, isNull);
      expect(runs.single.syndromeIds, {'S001'});
    });
  });
}
