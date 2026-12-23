// ─────────────────────────────────────────────────────────────
// 面板级：落库 → 读回 → 面板出现「本章 N 条观察未通过可数校验」，N 取库内真值
// （T-20261210-11 · 舰长 2026-12-10 批：「补键」不算修，要面板级用例）
//
// 走产品真实链路，一处都不许手抄：
//   观察行落库（markNoCountableFact=true ⇒ 每条记 reject_reason）
//   → SummaryObservationReader.readRound（present + 0 条目 + rejectedCount）
//   → DiagnosisSummaryCardPayload → insertDiagnosisSummaryCard（messages.content）
//   → getMessage 读回 → fromJson（旧实现此处退化成 absent）
//   → showDiagnosisDetailSheet（屏幕上必须出现带条数的空态，N = 库里真实条数）
// ─────────────────────────────────────────────────────────────

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/types/editor_observation_types.dart'
    show EditorObservation, EditorResult;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/widgets/diagnosis_detail_sheet.dart';

/// 不带可数事实的现象句（数字 / 位置词 / 跨章引用三选一全不命中）。
const String _noFactPhenomenon = '对话每句独立成段，情绪没落到句子里';

/// 带可数事实的现象句（「3 处」命中次数类）。
const String _withFactPhenomenon = '全章 3 处并列罗列都压在开头两段';

EditorResult _editorResult(List<String> phenomena) => EditorResult(
  possibleIntent: '表达情绪',
  intentConfidence: 'moderate',
  observations: [
    for (final p in phenomena)
      EditorObservation(
        dimension: 'dialogue_dynamics',
        dimensionName: '对话动态',
        phenomenon: p,
        evidence: const ['第 7 段'],
        readerImpact: '张力落在段间距上',
        observationVisibility: 'subtle',
        intentAlignment: 'aligned',
      ),
  ],
  overallImpression: '整体有潜力',
  strengths: const [],
);

void main() {
  late AppDatabase db;
  late SessionRepository sessionRepo;
  late EditorObservationRepository observationRepo;
  late String sessionId;
  const diagMsgId = 'diag-msg-1';

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    sessionRepo = SessionRepository(db);
    observationRepo = EditorObservationRepository(db);
    sessionId = await sessionRepo.createBlankSession();
    // 观察行以 message_id 关联诊断消息（FK / 轮次归属过滤都要求该行存在）。
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: diagMsgId,
            sessionId: sessionId,
            role: 'assistant',
            content: 'fixture 诊断正文',
          ),
        );
  });

  tearDown(() async => db.close());

  /// 整章通道落一条观察行（3 条现象句全部无可数事实 ⇒ 全被硬拦）。
  Future<void> _seedRejectedRow(int count) async {
    await observationRepo.insertEditorObservation(
      InsertEditorObservationParams(
        sessionId: sessionId,
        messageId: diagMsgId,
        editorResult: _editorResult(
          List.generate(count, (_) => _noFactPhenomenon),
        ),
        teacherTriggered: true,
        pronouncedCount: 0,
        againstCount: 0,
        markNoCountableFact: true,
      ),
    );
  }

  /// 落库 → 读回，返回面板要用的 payload 与库内 rejected 真值。
  Future<(DiagnosisSummaryCardPayload, int)> _storedCard() async {
    final snapshot = await SummaryObservationReader(
      observationRepo: observationRepo,
    ).readRound(sessionId: sessionId, diagnosisMessageId: diagMsgId);

    expect(
      snapshot.status,
      kObservationStatusPresent,
      reason: '有观察行 ⇒ 上游口径必须是 present（不是 absent）',
    );
    expect(snapshot.items, isEmpty, reason: '3 条现象句都无可数事实 ⇒ 条目全被挡');

    final cardId = await insertDiagnosisSummaryCard(
      sessionRepo,
      sessionId,
      DiagnosisSummaryCardPayload(
        conclusion: '本次有值得展开的地方',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: cardId0,
        observations: snapshot.items,
        observationStatus: snapshot.status,
        rejectedObservationCount: snapshot.rejectedCount,
      ),
    );

    final stored = await sessionRepo.getMessage(cardId);
    expect(stored, isNotNull);
    return (
      DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(stored!.content) as Map<String, dynamic>,
      ),
      snapshot.rejectedCount,
    );
  }

  Future<void> _openPanel(
    WidgetTester tester,
    DiagnosisSummaryCardPayload payload,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () =>
                  showDiagnosisDetailSheet(context, payload: payload),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('3 条全被硬拦：读回仍是 present，面板出「本章 3 条观察未通过可数校验」', (tester) async {
    await _seedRejectedRow(3);

    final (reloaded, dbRejected) = await _storedCard();

    expect(dbRejected, 3, reason: '库里确实是 3 条被拦');
    expect(
      reloaded.observationStatus,
      kObservationStatusPresent,
      reason: 'toJson 漏写 status ⇒ 读回按条目数回推 absent（本次真机缺陷）',
    );
    expect(reloaded.rejectedObservationCount, dbRejected, reason: '条数落库即失');

    await _openPanel(tester, reloaded);

    expect(find.text(kLayerPlot), findsOneWidget);
    expect(
      find.text('本章 3 条观察未通过可数校验'),
      findsOneWidget,
      reason: '面板没把库里的被拦条数说出来 ⇒ 用户看到的是「无现象」假象',
    );
    expect(find.byKey(kDetailPlotRejectedKey), findsOneWidget);
    expect(
      find.byKey(kDetailPlotAbsentKey),
      findsNothing,
      reason: '有数据却报「未能获取」= 状态被回推伪造',
    );
  });

  testWidgets('N 取库内真值：库里 2 条被拦 ⇒ 面板显示 2（不是硬编码、不是条目数）', (tester) async {
    await _seedRejectedRow(2);

    final (reloaded, dbRejected) = await _storedCard();
    expect(dbRejected, 2);

    await _openPanel(tester, reloaded);

    expect(find.text('本章 2 条观察未通过可数校验'), findsOneWidget);
    expect(find.textContaining('本章 3 条'), findsNothing);
  });

  testWidgets('反证：库内无可数事实但一条未被拦时不出条数空态（判据透传不造假）', (tester) async {
    await observationRepo.insertEditorObservation(
      InsertEditorObservationParams(
        sessionId: sessionId,
        messageId: diagMsgId,
        editorResult: _editorResult(const [_withFactPhenomenon]),
        teacherTriggered: true,
        pronouncedCount: 0,
        againstCount: 0,
        markNoCountableFact: true,
      ),
    );

    final snapshot = await SummaryObservationReader(
      observationRepo: observationRepo,
    ).readRound(sessionId: sessionId, diagnosisMessageId: diagMsgId);
    expect(snapshot.items, hasLength(1));
    expect(snapshot.rejectedCount, 0);

    final cardId = await insertDiagnosisSummaryCard(
      sessionRepo,
      sessionId,
      DiagnosisSummaryCardPayload(
        conclusion: '本次有值得展开的地方',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: cardId0,
        observations: snapshot.items,
        observationStatus: snapshot.status,
        rejectedObservationCount: snapshot.rejectedCount,
      ),
    );
    final stored = await sessionRepo.getMessage(cardId);
    final reloaded = DiagnosisSummaryCardPayload.fromJson(
      jsonDecode(stored!.content) as Map<String, dynamic>,
    );

    await _openPanel(tester, reloaded);

    expect(find.byKey(kDetailPlotRejectedKey), findsNothing);
    expect(find.textContaining('未通过可数校验'), findsNothing);
  });
}

/// 卡片自身的 diagnosisId 引用（与落库 message id 无关，取常量避免噪声）。
const String cardId0 = 'msg-status-db';
