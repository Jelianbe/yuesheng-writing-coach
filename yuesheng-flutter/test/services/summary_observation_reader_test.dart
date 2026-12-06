// ─────────────────────────────────────────────────────────────
// summary_observation_reader_test — T-20261206-05 AC1–AC3 回归钉
//
// 本批不新建对齐逻辑，只钉现有 SummaryObservationReader.readRound 的行为：
//   - AC1/AC2 两轮隔离：连续两轮诊断，第二轮不得显示第一轮观察；
//     变异 `_roundStartSec` 返回 0 ⇒ 本用例必红（施工记录见回执）。
//   - AC3 空态两分支：无数据（absent）/ 有记录无条目（present-empty）可区分。
//   - readRound 三边界：① 无上一条诊断 ② 有上一条诊断 ③ 仓储未装配退化。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';

String _observationJson(String phenomenon) => jsonEncode([
  {
    'dimension': 'pacing_control',
    'dimension_name': '节奏控制',
    'phenomenon': phenomenon,
    'evidence': ['前半段推进较慢'],
    'reader_impact': '容易让人觉得平淡',
    'observation_visibility': 'subtle',
    'intent_alignment': 'aligned',
  },
]);

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late EditorObservationRepository obsRepo;
  late DiagnosisRepository diagRepo;
  late String sessionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    obsRepo = EditorObservationRepository(db);
    diagRepo = DiagnosisRepository(db);
    sessionId = await sessionRepo.createBlankSession();
  });

  tearDown(() async => db.close());

  Future<void> insertMessage(String id, String role) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: id,
            sessionId: sessionId,
            role: role,
            content: 'fixture',
          ),
        );
  }

  Future<void> insertDiagnosis({
    required String messageId,
    required int ts,
  }) async {
    await db
        .into(db.diagnosisResults)
        .insert(
          DiagnosisResultsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: messageId,
            syndromes: const Value('[]'),
            suggestedActions: const Value('[]'),
            confidence: const Value(0.0),
            timestamp: Value(ts),
            createdAt: Value(ts),
          ),
        );
  }

  Future<void> insertObservation({
    required String messageId,
    required int ts,
    required String phenomenon,
    String? observationsJson,
  }) async {
    await insertMessage(messageId, 'assistant');
    await db
        .into(db.editorObservations)
        .insert(
          EditorObservationsCompanion.insert(
            id: generateUuid(),
            sessionId: sessionId,
            messageId: messageId,
            possibleIntent: '表达情绪',
            intentConfidence: 'moderate',
            observations: observationsJson ?? _observationJson(phenomenon),
            overallImpression: '整体有潜力',
            strengths: const Value('[]'),
            timestamp: Value(ts),
            createdAt: Value(ts),
          ),
        );
  }

  test('AC1/AC2 两轮隔离：第二轮不显示第一轮观察（跨轮不串）', () async {
    // 第一轮：诊断 d1(ts=100) 之前有观察 o1(ts=90)。
    await insertDiagnosis(messageId: 'd1', ts: 100);
    await insertObservation(messageId: 'o1', ts: 90, phenomenon: '第一轮独有现象');
    // 第二轮：诊断 d2(ts=200)，本轮窗口内没有新观察。
    await insertDiagnosis(messageId: 'd2', ts: 200);

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final round2 = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd2',
    );

    expect(round2.hasData, isFalse, reason: '第二轮窗口内无观察数据');
    expect(round2.items, isEmpty);
    expect(
      round2.items.any((o) => o.phenomenon == '第一轮独有现象'),
      isFalse,
      reason: '不得回读第一轮的陈旧观察',
    );
  });

  test('边界① 无上一条诊断：会话内观察全部计入本轮（since=0）', () async {
    await insertObservation(messageId: 'o0', ts: 50, phenomenon: '首轮观察');

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.hasData, isTrue);
    expect(snap.items.single.phenomenon, '首轮观察');
  });

  test('边界③ 诊断仓储未装配：退化为不限起点（since=0）；观察仓未装配 ⇒ 无数据', () async {
    await insertObservation(messageId: 'o0', ts: 50, phenomenon: '无诊断仓兜底');

    final degraded = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: null,
    );
    final snap = await degraded.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );
    expect(snap.hasData, isTrue, reason: '退化口径与批 1 取数一致：不限起点');
    expect(snap.items.single.phenomenon, '无诊断仓兜底');

    final noRepo = SummaryObservationReader(
      observationRepo: null,
      diagnosisRepo: null,
    );
    final empty = await noRepo.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );
    expect(empty.hasData, isFalse);
    expect(empty.items, isEmpty);
  });

  test('AC3 有记录无条目：hasData=true、items 空（对应「本轮剧情无异常」分支）', () async {
    await insertObservation(
      messageId: 'o0',
      ts: 50,
      phenomenon: '',
      observationsJson: '[]',
    );

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.hasData, isTrue, reason: '窗口内有观察记录，不是无数据');
    expect(snap.items, isEmpty);
  });
}
