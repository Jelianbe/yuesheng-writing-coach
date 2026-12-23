// ─────────────────────────────────────────────────────────────
// summary_observation_reader_test — T-20261206-05 AC1–AC3 回归钉
//
// 本批不新建对齐逻辑，只钉现有 SummaryObservationReader.readRound 的行为：
//   - AC1/AC2 两轮隔离：连续两轮诊断，第二轮不得显示第一轮观察；
//     变异 `_roundStartSec` 返回 0 ⇒ 本用例必红（施工记录见回执）。
//   - AC3 空态两分支：无数据（absent）/ 有记录无条目（present-empty）可区分。
//   - readRound 三边界：① 无上一条诊断 ② 有上一条诊断 ③ 仓储未装配退化。
//     T-20261218-01 起 ① 拆两态：本轮诊断行存在 ⇒ 锚本轮诊断 ts（AC1/AC2
//     回归钉）；诊断行缺失（无锚点）⇒ 退化 since=0。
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
import 'package:writingcoach/types/editor_observation_types.dart'
    show EditorObservation;
import 'package:writingcoach/utils/editor_countable_fact.dart'
    show hasCountableFact;
import 'package:writingcoach/services/evidence_ref.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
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

/// 两条 observation：一条带可数事实、一条不带（T-20261210-08 硬拦用例用）。
String _mixedObservationJson({
  required String withFact,
  required String withoutFact,
}) => jsonEncode([
  {
    'dimension': 'character_agency',
    'dimension_name': '角色主动性',
    'phenomenon': withFact,
    'evidence': ['开头第三段起由外部事件推动'],
    'reader_impact': '读者会觉得人物被推着走',
    'observation_visibility': 'prominent',
    'intent_alignment': 'against',
  },
  {
    'dimension': 'dialogue_dynamics',
    'dimension_name': '对话动态',
    'phenomenon': withoutFact,
    'evidence': ['并列句罗列'],
    'reader_impact': '辨识度偏低',
    'observation_visibility': 'subtle',
    'intent_alignment': 'aligned',
  },
]);

/// 单条观察的 JSON 夹具（`T-20261207-13` 乙案与 keep 上限用例共用）。
String _obsJson({
  String dimension = 'pacing_control',
  String dimensionName = '节奏控制',
  required String phenomenon,
  String alignment = 'aligned',
  String visibility = 'subtle',
}) => jsonEncode([
  {
    'dimension': dimension,
    'dimension_name': dimensionName,
    'phenomenon': phenomenon,
    'evidence': ['原文片段'],
    'reader_impact': '容易让人觉得平淡',
    'observation_visibility': visibility,
    'intent_alignment': alignment,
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
    String strengthsJson = '[]',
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
            strengths: Value(strengthsJson),
            timestamp: Value(ts),
            createdAt: Value(ts),
          ),
        );
  }

  test('AC1/AC2 两轮隔离：第二轮不显示第一轮观察（跨轮不串）', () async {
    // 第一轮：诊断 d1(ts=100) 之前有观察 o1(ts=90)。
    await insertDiagnosis(messageId: 'd1', ts: 100);
    await insertObservation(
      messageId: 'o1',
      ts: 90,
      phenomenon: '第一轮独有现象，出现两处',
    );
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
      round2.items.any((o) => o.phenomenon == '第一轮独有现象，出现两处'),
      isFalse,
      reason: '不得回读第一轮的陈旧观察',
    );
  });

  test('边界①-退化 诊断行缺失（无锚点）：退化为 since=0，会话内观察计入本轮', () async {
    // T-20261218-01：本用例未落本轮诊断行 ⇒ 无锚点可锚，走退化 since=0
    // （与批 1 取数口径一致）；空历史首轮（本轮诊断行存在）的新口径见下方
    // T-20261218-01 AC1 / AC2 两条回归钉。
    await insertObservation(messageId: 'o0', ts: 50, phenomenon: '首轮观察，出现两次');

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.hasData, isTrue);
    expect(snap.items.single.phenomenon, '首轮观察，出现两次');
    expect(snap.rejectedCount, 0, reason: '带计数事实的观察不被硬拦');
  });

  // ── T-20261218-01（A2 判红修复）：空历史首轮窗口锚点 ────────────────

  test('T-20261218-01 AC1 空历史首轮：旧快速观察行不并入，本轮入口行（同秒）保留', () async {
    // 本轮是会话首条诊断 d0(ts=200)；旧「快速观察」行挂非诊断 messageId，ts=50。
    await insertDiagnosis(messageId: 'd0', ts: 200);
    await insertObservation(
      messageId: 'old-quick-1',
      ts: 50,
      phenomenon: '旧轮独有现象，出现两处',
    );
    // 本轮入口轻观察：与诊断同秒落库（>= 起点必须保留）。
    await insertObservation(
      messageId: 'd0',
      ts: 200,
      phenomenon: '本轮观察现象，出现一处',
    );

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.hasData, isTrue);
    expect(snap.items.map((o) => o.phenomenon).toList(), ['本轮观察现象，出现一处']);
    expect(
      snap.items.any((o) => o.phenomenon == '旧轮独有现象，出现两处'),
      isFalse,
      reason: '空历史首轮不得并入早于本轮诊断的旧观察行',
    );
  });

  test('T-20261218-01 AC2 空历史首轮仅旧行（本轮无行）：不得被判 present', () async {
    await insertDiagnosis(messageId: 'd0', ts: 200);
    await insertObservation(
      messageId: 'old-quick-1',
      ts: 50,
      phenomenon: '旧轮独有现象，出现两处',
    );

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.hasData, isFalse, reason: '旧行不得冒充本轮窗口内数据');
    expect(snap.status, kObservationStatusAbsent);
    expect(snap.items, isEmpty);
  });

  test('边界③ 诊断仓储未装配：退化为不限起点（since=0）；观察仓未装配 ⇒ 无数据', () async {
    await insertObservation(messageId: 'o0', ts: 50, phenomenon: '无诊断仓兜底，出现两次');

    final degraded = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: null,
    );
    final snap = await degraded.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );
    expect(snap.hasData, isTrue, reason: '退化口径与批 1 取数一致：不限起点');
    expect(snap.items.single.phenomenon, '无诊断仓兜底，出现两次');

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
    expect(snap.rejectedCount, 0, reason: '无条目时没有可挡的观察，条数为 0');
  });

  test('AC4 行数/原始条数/通过数三分立：落库行数(3) ≠ 原始条数(4) ≠ 读取面通过数(2)', () async {
    // T-20261218-03 AC2：3 个落库观察行、共 4 条原始 observation
    // （2 条本章有据 + 1 条不可数 + 1 条 unbacked）。
    // 口径钉住：countObservations = 落库行数；items.length = 读取面通过数；
    // rejectedCount = 不可数条数；unbackedCount = 无据条数——三者互不混用。
    const chapterText =
        '雨夜，主角独自走在长街上，灯笼一盏盏灭了下去。'
        '他在巷口停了很久，最后推门进了茶楼。';
    await insertDiagnosis(messageId: 'd1', ts: 100);

    // 行 o1：一条章节有据 + 一条章节有据（单行承载 2 条原始 observation）。
    await insertObservation(
      messageId: 'o1',
      ts: 190,
      phenomenon: '主角被动跟随，出现两处',
      observationsJson: jsonEncode([
        {
          'dimension': 'pacing_control',
          'dimension_name': '节奏控制',
          'phenomenon': '主角被动跟随，出现两处',
          'evidence': ['他在巷口停了很久'],
          'reader_impact': '读者会觉得人物被推着走',
          'observation_visibility': 'subtle',
          'intent_alignment': 'aligned',
        },
        {
          'dimension': 'dialogue_dynamics',
          'dimension_name': '对话动态',
          'phenomenon': '对话推进偏慢，出现一处',
          'evidence': ['最后推门进了茶楼'],
          'reader_impact': '辨识度偏低',
          'observation_visibility': 'subtle',
          'intent_alignment': 'aligned',
        },
      ]),
    );
    // 行 o2：不可数（无计数事实）⇒ rejectedCount +1。
    await insertObservation(
      messageId: 'o2',
      ts: 180,
      phenomenon: '对话多用并列句，辨识度低',
      observationsJson: jsonEncode([
        {
          'dimension': 'character_depth',
          'dimension_name': '角色立体度',
          'phenomenon': '对话多用并列句，辨识度低',
          'evidence': ['他在巷口停了很久'],
          'reader_impact': '节奏拖沓',
          'observation_visibility': 'subtle',
          'intent_alignment': 'aligned',
        },
      ]),
    );
    // 行 o3：可数但引文两处都找不到 ⇒ unbackedCount +1。
    await insertObservation(
      messageId: 'o3',
      ts: 170,
      phenomenon: '主角情绪突兀，出现一处',
      observationsJson: jsonEncode([
        {
          'dimension': 'character_agency',
          'dimension_name': '角色主动性',
          'phenomenon': '主角情绪突兀，出现一处',
          'evidence': ['苏晚在祠堂前哭了整夜'],
          'reader_impact': '读者出戏',
          'observation_visibility': 'subtle',
          'intent_alignment': 'aligned',
        },
      ]),
    );

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd1',
      chapterText: chapterText,
    );

    expect(
      await obsRepo.countObservations(sessionId),
      3,
      reason: 'countObservations 口径 = 落库行数（3），不是原始条数也不是通过数',
    );
    expect(snap.items.length, 2, reason: '读取面通过数（2）= 本章有据且可数的原始 observation');
    expect(snap.rejectedCount, 1, reason: '1 条不可数计入 rejectedCount');
    expect(snap.unbackedCount, 1, reason: '1 条无据计入 unbackedCount');
  });

  test('必红 C · 可数事实硬拦：无计数的观察不进剧情层，只留带计数的并计条数', () async {
    // 同一轮里模型报两条：一条带可数事实（出现两处）、一条只有句子级特征。
    await insertObservation(
      messageId: 'o0',
      ts: 50,
      phenomenon: '人物一直被动，出现两处',
      observationsJson: _mixedObservationJson(
        withFact: '人物一直被动，出现两处',
        withoutFact: '对话多用并列句，辨识度低',
      ),
    );

    final reader = SummaryObservationReader(
      observationRepo: obsRepo,
      diagnosisRepo: diagRepo,
    );
    final snap = await reader.readRound(
      sessionId: sessionId,
      diagnosisMessageId: 'd0',
    );

    expect(snap.items.length, 1, reason: '无计数事实的那条被挡在剧情层外');
    expect(
      snap.items.single.phenomenon,
      '人物一直被动，出现两处',
      reason: '留下的必须是有可数事实的那条',
    );
    expect(
      snap.items.any((o) => o.phenomenon == '对话多用并列句，辨识度低'),
      isFalse,
      reason: '无计数事实的观察不得出现在面板条目里',
    );
    expect(snap.rejectedCount, 1, reason: '被挡条数如实计入，供「本章 N 条观察未通过可数校验」空态使用');
  });

  // ─────────────── T-20261207-13 乙案：keep 可达 + 条数上限 ───────────────

  group('keep 档可达与上限（T-20261207-13 AC1–AC3）', () {
    test('AC1 strengths 写维度中文名 ⇒ 该条进 keep（旧实现必红：域不相交）', () async {
      // 三条观察凑够上限分母（floor(3/3)=1），只有一条带命中 strengths。
      await insertObservation(
        messageId: 'o3',
        ts: 30,
        phenomenon: '第 3 段出现一处推进变慢',
        observationsJson: _obsJson(phenomenon: '第 3 段出现一处推进变慢'),
        strengthsJson: jsonEncode(['节奏控制']),
      );
      await insertObservation(
        messageId: 'o2',
        ts: 20,
        phenomenon: '第 2 段出现一处信息倾泻',
        observationsJson: _obsJson(
          dimension: 'theme_expression',
          dimensionName: '主题表达',
          phenomenon: '第 2 段出现一处信息倾泻',
        ),
      );
      await insertObservation(
        messageId: 'o1',
        ts: 10,
        phenomenon: '第 1 段出现一处场景跳转',
        observationsJson: _obsJson(
          dimension: 'plot_mechanics',
          dimensionName: '情节机制',
          phenomenon: '第 1 段出现一处场景跳转',
        ),
      );

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd0',
      );

      expect(snap.items.length, 3);
      final kept = snap.items.where((o) => o.tier == 'keep').toList();
      expect(kept.length, 1, reason: 'AC1：strengths 命中维度（中文名）的条目必须进 keep');
      expect(
        kept.single.phenomenon,
        '第 3 段出现一处推进变慢',
        reason: 'keep 必须命中带 strengths 的那条',
      );
      expect(
        snap.items
            .where((o) => o.tier == 'keep')
            .any((o) => o.phenomenon == '第 2 段出现一处信息倾泻'),
        isFalse,
        reason: '没有 strengths 的条目不得进 keep',
      );
    });

    test(
      'AC2 aligned + pronounced ⇒ 仍 watch（命中 strengths 也不得藏进 keep）',
      () async {
        await insertObservation(
          messageId: 'o3',
          ts: 30,
          phenomenon: '第 3 段出现一处显著冲突',
          observationsJson: _obsJson(
            dimension: 'conflict_dynamics',
            dimensionName: '冲突动态',
            phenomenon: '第 3 段出现一处显著冲突',
            visibility: 'pronounced',
          ),
          strengthsJson: jsonEncode(['冲突动态']),
        );
        await insertObservation(
          messageId: 'o2',
          ts: 20,
          phenomenon: '第 2 段出现一处信息倾泻',
          observationsJson: _obsJson(
            dimension: 'theme_expression',
            dimensionName: '主题表达',
            phenomenon: '第 2 段出现一处信息倾泻',
          ),
        );
        await insertObservation(
          messageId: 'o1',
          ts: 10,
          phenomenon: '第 1 段出现一处场景跳转',
          observationsJson: _obsJson(
            dimension: 'plot_mechanics',
            dimensionName: '情节机制',
            phenomenon: '第 1 段出现一处场景跳转',
          ),
        );

        final reader = SummaryObservationReader(
          observationRepo: obsRepo,
          diagnosisRepo: diagRepo,
        );
        final snap = await reader.readRound(
          sessionId: sessionId,
          diagnosisMessageId: 'd0',
        );

        final pronounced = snap.items.firstWhere(
          (o) => o.phenomenon == '第 3 段出现一处显著冲突',
        );
        expect(
          pronounced.tier,
          'watch',
          reason: 'AC2 冲突裁决：显著信号不得因 strengths 命中而进「值得保留」',
        );
      },
    );

    test('AC3-a 三条观察全命中 ⇒ keep 只留 1 条，其余降回 style', () async {
      for (var i = 0; i < 3; i++) {
        final ts = 10 * (i + 1);
        final phenomenon = '第 ${i + 1} 段出现一处推进变慢';
        await insertObservation(
          messageId: 'o${i + 1}',
          ts: ts,
          phenomenon: phenomenon,
          observationsJson: _obsJson(phenomenon: phenomenon),
          strengthsJson: jsonEncode(['节奏控制']),
        );
      }

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd0',
      );

      final keep = snap.items.where((o) => o.tier == 'keep').toList();
      final style = snap.items.where((o) => o.tier == 'style').toList();
      expect(keep.length, 1, reason: 'floor(3/3)=1 ⇒ 上限 1 条');
      expect(style.length, 2, reason: '超限的 keep 降回 style，不丢条目');
      expect(
        keep.single.phenomenon,
        '第 3 段出现一处推进变慢',
        reason: '「前 2 条」= 先出现（timestamp DESC）的条目',
      );
    });

    test('AC3-b 六条观察全命中 ⇒ keep 封顶 2 条（硬顶不随观察条数放宽）', () async {
      for (var i = 0; i < 6; i++) {
        final ts = 10 * (i + 1);
        final phenomenon = '第 ${i + 1} 段出现一处推进变慢';
        await insertObservation(
          messageId: 'o${i + 1}',
          ts: ts,
          phenomenon: phenomenon,
          observationsJson: _obsJson(phenomenon: phenomenon),
          strengthsJson: jsonEncode(['节奏控制']),
        );
      }

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd0',
      );

      final keep = snap.items.where((o) => o.tier == 'keep').toList();
      expect(keep.length, 2, reason: 'AC3 硬顶：keep 至多 2 条');
      expect(snap.items.where((o) => o.tier == 'style').length, 4);
      expect(keep.map((o) => o.phenomenon).toSet(), {
        '第 6 段出现一处推进变慢',
        '第 5 段出现一处推进变慢',
      }, reason: '上限内只展示先出现的两条');
    });

    test('AC3-c 两条观察全命中 ⇒ 0 条 keep（floor(2/3)=0 的口径后果，如实钉住）', () async {
      for (var i = 0; i < 2; i++) {
        final ts = 10 * (i + 1);
        final phenomenon = '第 ${i + 1} 段出现一处推进变慢';
        await insertObservation(
          messageId: 'o${i + 1}',
          ts: ts,
          phenomenon: phenomenon,
          observationsJson: _obsJson(phenomenon: phenomenon),
          strengthsJson: jsonEncode(['节奏控制']),
        );
      }

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd0',
      );

      expect(snap.items.length, 2);
      expect(
        snap.items.where((o) => o.tier == 'keep'),
        isEmpty,
        reason: '观察条数 < 3 时 keep 上限为 0 —— 这是 U3 口径的直接后果，不是 bug',
      );
    });
  });

  group('来源绑定分流（2026-12-11 · evidence{source,span}）', () {
    const chapter =
        '雨夜，主角独自走在长街上，灯笼一盏盏灭了下去。他在巷口停了很久，'
        '最后推门进了茶楼。';
    const outline = '设定：苏晚是本城顾家的养女；族规规定外人不得入祠。';

    /// 一条带可数事实的观察，evidence 由调用方指定。
    String jsonWithEvidence(List<String> evidence, {String? phenomenon}) =>
        jsonEncode([
          {
            'dimension': 'plot_progression',
            'dimension_name': '剧情推进',
            'phenomenon': phenomenon ?? '第 3 段起连续两段没有推进',
            'evidence': evidence,
            'reader_impact': '读者会觉得停滞',
            'observation_visibility': 'prominent',
            'intent_alignment': 'aligned',
          },
        ]);

    test('引文逐字在本章 ⇒ 进剧情层（chapter）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['他在巷口停了很久']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
      );
      expect(snap.items.length, 1);
      expect(snap.unbackedCount, 0);
      expect(snap.outlineSourcedCount, 0);
    });

    test('引文只在设定材料 ⇒ 不进剧情层，单列 outline 计数（不是编造）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['族规规定外人不得入祠']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
        outlineText: outline,
      );
      expect(snap.items, isEmpty, reason: 'source=outline 不得进本章剧情层');
      expect(snap.outlineSourcedCount, 1);
      expect(snap.unbackedCount, 0, reason: 'outline 不许混进 unbacked');
    });

    test('两处都没有 ⇒ unbacked（且不给设定材料时同一句也归 unbacked）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['苏晚在祠堂前哭了整夜']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final noOutline = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
      );
      expect(noOutline.unbackedCount, 1);
      expect(noOutline.outlineSourcedCount, 0);

      final withOutline = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
        outlineText: outline,
      );
      expect(withOutline.unbackedCount, 1, reason: '给了设定材料也找不到 ⇒ 仍是 none');
      expect(withOutline.outlineSourcedCount, 0);
    });

    test('全是短引文（< 4 字）⇒ 不进剧情层，记 shortSkippedCount（不是 unbacked）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['长街上']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
      );
      expect(snap.items, isEmpty);
      expect(snap.shortSkippedCount, 1);
      expect(snap.unbackedCount, 0, reason: '短引文跳过不许混进 unbacked');
    });

    test('一短两长 ⇒ 仍进剧情层（短引文不参与整组否决）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['长街上', '他在巷口停了很久', '最后推门进了茶楼']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
      );
      expect(snap.items.length, 1);
      expect(snap.shortSkippedCount, 0);
      expect(snap.unbackedCount, 0);
    });

    // ── G8（2026-12-12）：outlineText 接线到 readRound，outlineSourcedCount 出真值 ──

    test('G8-1 只在设定库出现的证据 ⇒ outline、count=1，不进剧情层 items', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['族规规定外人不得入祠']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
        outlineText: outline,
      );
      expect(snap.items, isEmpty, reason: 'outline 归类不得进本章剧情层 items');
      expect(snap.outlineSourcedCount, 1);
      expect(snap.unbackedCount, 0, reason: 'outline 不许混进 unbacked');
    });

    test('G8-2 同一句同时在正文与设定 ⇒ 判 chapter（本章优先未被接通破坏）', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: 'x',
        observationsJson: jsonWithEvidence(['他在巷口停了很久']),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
        outlineText: '设定：他在巷口停了很久，随后退入暗处。',
      );
      expect(snap.items.length, 1, reason: '本章优先 ⇒ 该条进剧情层');
      expect(snap.outlineSourcedCount, 0);
      expect(snap.unbackedCount, 0);
    });

    test('G8-3 整章跑一轮：count=逐条判 outline 的命中数，且与 payload JSON 相等', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      // 本章有据一条。
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: '第 1 段起信息呈现偏直，出现两处',
        observationsJson: jsonWithEvidence([
          '最后推门进了茶楼',
        ], phenomenon: '第 1 段起信息呈现偏直，出现两处'),
      );
      // 仅设定有据一条。
      await insertObservation(
        messageId: 'o2',
        ts: 180,
        phenomenon: '第 2 段起设定复述偏多，出现一处',
        observationsJson: jsonWithEvidence([
          '族规规定外人不得入祠',
        ], phenomenon: '第 2 段起设定复述偏多，出现一处'),
      );
      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapter,
        outlineText: outline,
      );
      expect(snap.items.length, 1, reason: '仅本章有据的那条进剧情层');
      expect(snap.outlineSourcedCount, 1, reason: '逐条判为 outline 的命中数 = 1');

      final payload = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'd1',
        outlineSourcedCount: snap.outlineSourcedCount,
      );
      final json = payload.toJson();
      expect(
        json['outlineSourcedCount'],
        1,
        reason: 'payload JSON 与 reader 计数同一真源',
      );
      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(restored.outlineSourcedCount, 1);
    });

    test(
      'G8-4 反向闸：outlineText=null ⇒ 与接线前一致（count=0，不产生 outline 归类）',
      () async {
        await insertDiagnosis(messageId: 'd1', ts: 100);
        await insertObservation(
          messageId: 'o1',
          ts: 190,
          phenomenon: 'x',
          observationsJson: jsonWithEvidence(['族规规定外人不得入祠']),
        );
        final reader = SummaryObservationReader(
          observationRepo: obsRepo,
          diagnosisRepo: diagRepo,
        );
        // 不传 outlineText（null = 该来源未测，不是「0 命中」）。
        final snap = await reader.readRound(
          sessionId: sessionId,
          diagnosisMessageId: 'd1',
          chapterText: chapter,
        );
        expect(snap.outlineSourcedCount, 0);
        expect(snap.items, isEmpty, reason: '未测设定 ⇒ 该句按 none 处理，不进剧情层');
        expect(
          snap.unbackedCount,
          1,
          reason: '接线前行为：两处都找不到 ⇒ unbacked，不是 outline',
        );
      },
    );
  });

  // ── G8 受控样本（2026-12-12 · 虚构场景；三条证伪 + 条目可回溯）─────────
  //
  // 样本文本落 outputs/g8-controlled-sample.json，真机段照抄；本批只验到
  // 单元/夹具层级（真机段未跑，不许写成「G8 已真机验证」）。
  group('G8 受控样本（虚构场景三条证伪）', () {
    const chapterText =
        '林渡在黄昏时分登上礁石，海风吹得外衣猎猎作响。他背着旧帆布包，'
        '包里装着半壶凉水和一卷海图。潮水一层层漫过滩涂，把碎贝壳推到木桩脚下。'
        '远处浮标随着浪头起伏，橙红色的灯一盏接一盏亮起。他在栈桥头停下，'
        '回头望了一眼山下的渔村。岸边的渔网晾在竹竿上，水珠顺着网眼往下滴落。'
        '一只白鸥掠过浪尖，朝灯塔的方向飞去。石阶湿滑，他扶着栏杆慢慢往上走。'
        '塔顶的灯室积着薄灰，窗玻璃上留着盐渍。他推开木门，门轴发出一声沉闷的吱呀。';
    const outlineText =
        '设定：林渡是北港渔村人，幼年随父亲出海打鱼。'
        '设定：村规规定外乡人不得进入灯塔顶层。'
        '设定：旧帆布包是林渡母亲留下的遗物。';

    String obsJson({
      required String dimension,
      required String dimensionName,
      required String phenomenon,
      required List<String> evidence,
      String alignment = 'aligned',
    }) => jsonEncode([
      {
        'dimension': dimension,
        'dimension_name': dimensionName,
        'phenomenon': phenomenon,
        'evidence': evidence,
        'reader_impact': '读者会留意该处',
        'observation_visibility': 'pronounced',
        'intent_alignment': alignment,
      },
    ]);

    /// 独立逐条归类（不走 reader 内部 tally）：先过可数事实闸，再按证据组判源。
    Future<int> countOutlineRows() async {
      final rows = await obsRepo.getObservationsSince(sessionId, 0, limit: 50);
      var outline = 0;
      for (final row in rows) {
        for (final EditorObservation o
            in deserializeObservations(row.observations) ?? const []) {
          if (!hasCountableFact(o.phenomenon)) continue;
          final attr = attributeEvidence(
            o.evidence,
            chapterText: chapterText,
            outlineText: outlineText,
          );
          if (attr.source == EvidenceSource.outline) outline++;
        }
      }
      return outline;
    }

    test('A 引文只在设定材料 ⇒ source=outline、count=1、items 空、unbacked=0', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: '第 2 段起设定复述偏多，出现一处',
        observationsJson: obsJson(
          dimension: 'theme_expression',
          dimensionName: '主题表达',
          phenomenon: '第 2 段起设定复述偏多，出现一处',
          evidence: ['外乡人不得进入灯塔顶层'],
          alignment: 'against',
        ),
      );

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapterText,
        outlineText: outlineText,
      );

      expect(snap.items, isEmpty, reason: 'outline 归类不得进本章剧情层 items');
      expect(snap.outlineSourcedCount, 1);
      expect(snap.unbackedCount, 0, reason: 'outline 不许混进 unbacked');
      expect(snap.shortSkippedCount, 0, reason: '引文 >=4 字，不进 shortSkipped');
    });

    test('B 同一句正文与设定都有 ⇒ 判 chapter、items=1、outlineSourcedCount=0', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: '开头一段人物随身物件被提及，出现一处',
        observationsJson: obsJson(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '开头一段人物随身物件被提及，出现一处',
          evidence: ['旧帆布包'],
        ),
      );

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapterText,
        outlineText: outlineText,
      );

      expect(snap.items.length, 1, reason: '本章优先 ⇒ 该条进剧情层');
      expect(snap.items.single.phenomenon, '开头一段人物随身物件被提及，出现一处');
      expect(snap.outlineSourcedCount, 0);
      expect(snap.unbackedCount, 0);
    });

    test(
      'C 同一轮 chapter+outline ⇒ count=逐条 outline 条数，items 只含 chapter',
      () async {
        await insertDiagnosis(messageId: 'd1', ts: 100);
        await insertObservation(
          messageId: 'o1',
          ts: 190,
          phenomenon: '开头一段人物随身物件被提及，出现一处',
          observationsJson: obsJson(
            dimension: 'pacing_control',
            dimensionName: '节奏控制',
            phenomenon: '开头一段人物随身物件被提及，出现一处',
            evidence: ['旧帆布包'],
          ),
        );
        await insertObservation(
          messageId: 'o2',
          ts: 180,
          phenomenon: '第 2 段起设定复述偏多，出现一处',
          observationsJson: obsJson(
            dimension: 'theme_expression',
            dimensionName: '主题表达',
            phenomenon: '第 2 段起设定复述偏多，出现一处',
            evidence: ['外乡人不得进入灯塔顶层'],
            alignment: 'against',
          ),
        );

        final reader = SummaryObservationReader(
          observationRepo: obsRepo,
          diagnosisRepo: diagRepo,
        );
        final snap = await reader.readRound(
          sessionId: sessionId,
          diagnosisMessageId: 'd1',
          chapterText: chapterText,
          outlineText: outlineText,
        );

        // 逐条独立判源，再与 reader 计数对账（不许只断言总数）。
        final perRowOutline = await countOutlineRows();
        expect(perRowOutline, 1, reason: '逐条归类：仅设定复述那条判 outline');
        expect(
          snap.outlineSourcedCount,
          perRowOutline,
          reason: 'reader 计数与逐条一致',
        );
        expect(snap.items.length, 1, reason: 'items 只含本章有据的那条');
        expect(snap.items.single.phenomenon, '开头一段人物随身物件被提及，出现一处');
        expect(
          snap.items.any((o) => o.phenomenon == '第 2 段起设定复述偏多，出现一处'),
          isFalse,
          reason: 'outline 那条不得混进剧情层 items',
        );
        expect(snap.unbackedCount, 0);
      },
    );

    test('条目可回溯：每个 item 的 (dimension+phenomenon) 键都在本轮窗口行集合里', () async {
      await insertDiagnosis(messageId: 'd1', ts: 100);
      await insertObservation(
        messageId: 'o1',
        ts: 190,
        phenomenon: '开头一段人物随身物件被提及，出现一处',
        observationsJson: obsJson(
          dimension: 'pacing_control',
          dimensionName: '节奏控制',
          phenomenon: '开头一段人物随身物件被提及，出现一处',
          evidence: ['旧帆布包'],
        ),
      );
      await insertObservation(
        messageId: 'o2',
        ts: 180,
        phenomenon: '第 2 段起设定复述偏多，出现一处',
        observationsJson: obsJson(
          dimension: 'theme_expression',
          dimensionName: '主题表达',
          phenomenon: '第 2 段起设定复述偏多，出现一处',
          evidence: ['外乡人不得进入灯塔顶层'],
          alignment: 'against',
        ),
      );

      final reader = SummaryObservationReader(
        observationRepo: obsRepo,
        diagnosisRepo: diagRepo,
      );
      final snap = await reader.readRound(
        sessionId: sessionId,
        diagnosisMessageId: 'd1',
        chapterText: chapterText,
        outlineText: outlineText,
      );

      final rows = await obsRepo.getObservationsSince(sessionId, 0, limit: 50);
      final windowKeys = <String>{
        for (final row in rows)
          for (final EditorObservation o
              in deserializeObservations(row.observations) ?? const [])
            '${o.dimension}\u001F${o.phenomenon}',
      };
      for (final item in snap.items) {
        final key = '${item.dimension}\u001F${item.phenomenon}';
        expect(
          windowKeys.contains(key),
          isTrue,
          reason: 'item 键 $key 必须能回溯到本轮窗口观察行',
        );
      }
    });
  });
}
