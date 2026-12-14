// ─────────────────────────────────────────────────────────────
// 第 14 处读点夹具（2026-12-14 · 舰长批）
//
// 缺口：`session_harvest_assembler._buildDiff` 的 `recurring = cur ∩ prev`
// 直接数 `diagnosis_results` 原始症候 id，只有 `gone` 那支查
// `resolvedSyndromeIds`（status='resolved'），从不读注册表 `removed_at`。
// 结果：用户已移除的症候只要模型复报，就仍算进收口卡「复现 N」。
//
// 修法：`_buildDiff` 先取 `removedSyndromeIds(sessionId)`，两侧都剔除。
//
// 三条夹具（舰长指定）：
//   F1 已移除 id 不进 `recurring`
//   F2 已移除但本轮复报 ⇒ 不进 `confirmedRemoved`（也不进 `added` / `notRepeated`）
//   F3 未移除路径逐例不变（旧行为对拍）
// 另加 F4：摘要卡上屏剔除纯函数（同链第二处）
//
// 点名跑法：
//   flutter test test/services/harvest_removed_diff_test.dart --plain-name "F1"
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matcher/matcher.dart' as matcher;

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/edit_diff_event_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/chapter_completion_querier.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart'
    show dropRemovedSyndromes;
import 'package:writingcoach/services/session_harvest_assembler.dart';
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/services/harvest_diff.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show SessionHarvestPayload;

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late DiagnosisRepository diagRepo;
  late SessionHarvestAssembler assembler;
  late String msId;
  late String chId;
  late String sid;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    diagRepo = DiagnosisRepository(db);
    final chapterRepo = ChapterRepository(db);
    final mRepo = ManuscriptRepository(db);
    msId = await mRepo.createManuscript(title: 'ms-1');
    chId = await chapterRepo.createChapter(msId, title: 'ch-1', content: 'x');
    assembler = SessionHarvestAssembler(
      diagRepo: diagRepo,
      trainingRepo: TrainingResultRepository(db),
      completionQuerier: ChapterCompletionQuerier(
        EditDiffEventRepository(db),
        AppStateRepository(db),
        chapterRepo,
      ),
      sessionRepo: sessionRepo,
    );
    sid = await sessionRepo.getOrCreateSessionForChapter(msId, chId);
  });

  tearDown(() async => db.close());

  Map<String, dynamic> syn(
    String id, {
    String name = '症候',
    String sev = 'L2',
  }) => {
    'syndrome_id': id,
    'name': name,
    'severity': sev,
    'evidence': ['x'],
    'explanation': 'y',
  };

  /// 落一轮诊断并把 `timestamp` 钉成 [ts]（内存库排序用，避免同秒并列）。
  Future<void> commitDiag(List<String> ids, {required int ts}) async {
    final msgId = 'm-$ts';
    await diagRepo.commitDiagnosis(
      DiagnosisInput(
        sessionId: sid,
        messageId: msgId,
        syndromes: ids.map((i) => syn(i)).toList(),
        suggestedActions: const [],
        confidence: 0.5,
      ),
    );
    await db.customStatement(
      'UPDATE diagnosis_results SET timestamp = ? WHERE session_id = ? AND message_id = ?',
      [ts, sid, msgId],
    );
  }

  /// 取收口卡 diff（会话内唯一一条 session_harvest 消息）。
  Future<HarvestDiff?> diffOf() async {
    final msgs = await sessionRepo.listMessages(sid);
    // F3 同例内两次装配 ⇒ 取最新一张（列表按时间升序，后插在后）。
    final card = msgs.where((m) => m.messageType == 'session_harvest').last;
    return SessionHarvestPayload.fromJson(
      jsonDecode(card.content) as Map<String, dynamic>,
    ).diff;
  }

  test('F1 已移除症候不进 recurring（两轮都报同一条，移除后仍复报）', () async {
    await commitDiag(['P001', 'P004'], ts: 1);
    await diagRepo.removeProblem(sid, 'P004');
    await commitDiag(['P001', 'P004'], ts: 2);

    await assembler.assembleAndInsert(
      sessionId: sid,
      currentSyndromes: const [
        (id: 'P001', severity: 'L1'),
        (id: 'P004', severity: 'L2'),
      ],
    );

    final diff = await diffOf();
    expect(diff, matcher.isNotNull);
    expect(diff!.recurring, 1, reason: '只剩 P001 算复现；已移除的 P004 不得计入');
    expect(diff.added, 0);
    expect(diff.confirmedRemoved, 0);
    expect(diff.notRepeated, 0, reason: '移除不是「本轮没再报」，不进 notRepeated');
  });

  test('F2 已移除且本轮未复报 ⇒ 不计 confirmedRemoved（无「消失」事实）', () async {
    await commitDiag(['P004'], ts: 1);
    await diagRepo.removeProblem(sid, 'P004');
    await commitDiag(['P001'], ts: 2);

    await assembler.assembleAndInsert(
      sessionId: sid,
      currentSyndromes: const [(id: 'P001', severity: 'L1')],
    );

    final diff = await diffOf();
    expect(diff!.added, 1, reason: 'P001 是新增');
    expect(
      diff.confirmedRemoved,
      0,
      reason: 'P004 是被用户移除的，不满足「消失 ∩ 已 resolved」，不得计确证消失',
    );
    expect(diff.notRepeated, 0, reason: '移除本身不是「未复现」，不得计 notRepeated');
    expect(diff.recurring, 0);
  });

  test('F3 未移除路径逐例不变（旧行为对拍）', () async {
    // 3a：新增 + 复现
    await commitDiag(['P001'], ts: 10);
    await commitDiag(['P001', 'P002'], ts: 11);
    await assembler.assembleAndInsert(
      sessionId: sid,
      currentSyndromes: const [
        (id: 'P001', severity: 'L1'),
        (id: 'P002', severity: 'L2'),
      ],
    );
    final d1 = await diffOf();
    expect(d1!.added, 1);
    expect(d1.recurring, 1);
    expect(d1.confirmedRemoved, 0);
    expect(d1.notRepeated, 0);

    // 3b：消失 + 已 resolved ⇒ confirmedRemoved 1 / notRepeated 1
    await commitDiag(['P001', 'P002', 'P003'], ts: 20);
    await diagRepo.resolveSyndromesBatch(sid, ['P002']);
    await commitDiag(['P001'], ts: 21);
    await assembler.assembleAndInsert(
      sessionId: sid,
      currentSyndromes: const [(id: 'P001', severity: 'L1')],
    );
    final d2 = await diffOf();
    expect(d2!.added, 0);
    expect(d2.recurring, 1);
    expect(d2.confirmedRemoved, 1, reason: 'P002 消失且已 resolved');
    expect(d2.notRepeated, 1, reason: 'P003 消失但未 resolved');
  });

  test('F4 摘要卡上屏剔除纯函数（空集/无命中不复制对象）', () {
    const d = ParsedDiagnosis(
      syndromes: [],
      suggestedActions: [],
      confidence: 0.8,
    );
    expect(identical(dropRemovedSyndromes(d, const {}), d), isTrue);
    expect(
      identical(dropRemovedSyndromes(d, {'P004'}), d),
      isTrue,
      reason: '没有可剥的 ⇒ 原对象返回',
    );

    final withTwo = ParsedDiagnosis(
      syndromes: [
        Syndrome(
          syndromeId: 'P001',
          name: 'a',
          severity: Severity.fromString('L1')!,
          evidence: const ['x'],
          explanation: 'y',
        ),
        Syndrome(
          syndromeId: 'P004',
          name: 'b',
          severity: Severity.fromString('L2')!,
          evidence: const ['x'],
          explanation: 'y',
        ),
      ],
      suggestedActions: const [],
      confidence: 0.8,
    );
    final stripped = dropRemovedSyndromes(withTwo, {'P004'});
    expect(stripped.syndromes.map((s) => s.syndromeId), ['P001']);
    expect(withTwo.syndromes.length, 2, reason: '原对象不被就地修改');
  });
}
