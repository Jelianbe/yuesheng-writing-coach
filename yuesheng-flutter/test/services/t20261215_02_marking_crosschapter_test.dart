// ─────────────────────────────────────────────────────────────
// T-20261215-02 自测：读侧消费落库标记 + 跨章归属
//
// 覆盖：
//   R1 跨章命中单列 cross_chapter，不进 unbacked/outline/shortSkipped；
//      不传跨章参时旧例逐字零回归。
//   R2 提交链不新增库读（见回执：commitDiagnosis 事务内无新查询，
//      跨章判定只在读侧；本文件以 attributeEvidence 不传参的零回归钉兜底）。
//   R4 未测（三键皆无）与核了不中（verified=false）两态分开：未测不标灰、
//      不惩罚；不中 → 症候保留、引文标灰标注「未在正文核实」、不计入 backed、
//      上下文不注入该引文。
//   DiagnosisSyndromeCard 新字段往返稳定；旧 payload 缺键 ⇒ 空表、显示同现状。
//   短引文 skipped 不判假（不算编造）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/chat_context_syndrome_sections.dart'
    show SyndromeEvidence, buildEvidenceText;
import 'package:writingcoach/services/evidence_ref.dart';
import 'package:writingcoach/services/message_card_service.dart';
import 'package:writingcoach/services/quote_verifier.dart';
import 'package:writingcoach/services/summary_observation_reader.dart';
import 'package:writingcoach/services/syndrome_cards.dart';
import 'package:writingcoach/types/teaching_types.dart';

const String _chapter =
    '雨夜，主角独自走在长街上，灯笼一盏盏灭了下去。'
    '他在巷口停了很久，最后推门进了茶楼。';

const String _otherChapter = '苏晚在祠堂前哭了整夜，一直等到天色泛白。';

const String _outline = '设定：苏晚是本城顾家的养女；族规规定外人不得入祠。';

ParsedDiagnosis _diagnosis(List<Syndrome> syndromes) => ParsedDiagnosis(
  syndromes: syndromes,
  suggestedActions: const [],
  confidence: 0.8,
);

Syndrome _syndrome(String id, List<String> evidence) => Syndrome(
  syndromeId: id,
  name: '视角跳跃',
  severity: Severity.l2,
  evidence: evidence,
  explanation: '示例解释',
);

/// 已测、一条未核（verified=false）的标记夹具。
Map<String, dynamic> _markedOneUnverified() => {
  'syndrome_id': 'P001',
  'evidence_verification': [
    {'quote': '茶楼里人声嘈杂', 'verified': false},
    {'quote': '长街上灯火稀疏', 'verified': true},
  ],
  'unverified_quotes': ['茶楼里人声嘈杂'],
};

void main() {
  group('R1 跨章归属（evidence_ref）', () {
    test('本章逐字命中 ⇒ chapter（既有口径零回归）', () {
      final ref = locateEvidence(
        '他在巷口停了很久',
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(ref.source, EvidenceSource.chapter);
    });

    test('仅跨章命中 ⇒ crossChapter，单列计数且不并入 unsupported/outline/chapter', () {
      final a = attributeEvidence(
        ['苏晚在祠堂前哭了整夜'],
        chapterText: _chapter,
        outlineText: _outline,
        otherChaptersText: [_otherChapter],
      );
      expect(a.source, EvidenceSource.crossChapter);
      expect(a.crossChapterBacked, 1);
      expect(a.chapterBacked, 0);
      expect(a.outlineBacked, 0);
      expect(a.unsupported, 0);
      expect(a.shortSkipped, 0);
      expect(a.backed, isTrue);
    });

    test('本章+跨章混源 ⇒ 整组 crossChapter，单列计数，不上本章剧情层', () {
      final a = attributeEvidence(
        ['他在巷口停了很久', '苏晚在祠堂前哭了整夜'],
        chapterText: _chapter,
        otherChaptersText: [_otherChapter],
      );
      expect(a.source, EvidenceSource.crossChapter);
      expect(a.crossChapterBacked, 1);
      expect(a.chapterBacked, 1);
      expect(a.outlineBacked, 0);
      expect(a.unsupported, 0);
      expect(a.shortSkipped, 0);
    });

    test('同句本章 + 跨章都有 ⇒ 本章优先（本章最高优先）', () {
      final other = '他在巷口停了很久，风从门缝里钻进来。';
      final ref = locateEvidence(
        '他在巷口停了很久',
        chapterText: _chapter,
        otherChaptersText: [other],
      );
      expect(ref.source, EvidenceSource.chapter);
    });

    test('不传跨章参：仅跨章句 ⇒ none + notFound（旧例逐字零回归）', () {
      final ref = locateEvidence(
        '苏晚在祠堂前哭了整夜',
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(ref.source, EvidenceSource.none);
      expect(ref.verdict, QuoteVerdict.notFound);

      final a = attributeEvidence(
        ['苏晚在祠堂前哭了整夜'],
        chapterText: _chapter,
        outlineText: _outline,
      );
      expect(a.source, EvidenceSource.none);
      expect(a.crossChapterBacked, 0);
      expect(a.unsupported, 1);
    });

    test('短引文跨章 ⇒ skipped，不判假（shortSkipped 单列、unsupported=0）', () {
      final a = attributeEvidence(
        ['茶楼'],
        chapterText: _chapter,
        otherChaptersText: [_otherChapter],
      );
      expect(a.source, EvidenceSource.none);
      expect(a.refs.single.verdict, QuoteVerdict.skipped);
      expect(a.shortSkipped, 1);
      expect(a.unsupported, 0);
      expect(a.crossChapterBacked, 0);
    });

    test('code 往返：cross_chapter ⇒ crossChapter；未知码 ⇒ none', () {
      expect(
        evidenceSourceFromCode('cross_chapter'),
        EvidenceSource.crossChapter,
      );
      expect(EvidenceSource.crossChapter.code, 'cross_chapter');
      expect(evidenceSourceFromCode('weird'), EvidenceSource.none);
    });
  });

  group('R4 读侧标记消费（syndrome_cards / 卡片 payload）', () {
    test('未测（三键皆无 / 无标记）⇒ 回退现状闸，不标灰、不计未核', () {
      final diagnosis = _diagnosis([
        _syndrome('P001', ['茶楼里人声嘈杂', '长街上灯火稀疏']),
      ]);
      // 现状闸：只留逐字命中本章正文的引文。
      final cards = syndromeCardsForDisplay(diagnosis, chapterText: '茶楼里人声嘈杂。');
      expect(cards.single.evidence, ['茶楼里人声嘈杂']);
      expect(cards.single.unverifiedEvidence, isEmpty, reason: '未测 ⇒ 不标灰');
    });

    test('已测、verified=false ⇒ 引文全保留，未核引文进 unverifiedEvidence', () {
      final diagnosis = _diagnosis([
        _syndrome('P001', ['茶楼里人声嘈杂', '长街上灯火稀疏']),
      ]);
      final cards = syndromeCardsForDisplay(
        diagnosis,
        chapterText: '本章正文不涉这两句。',
        markedBySyndromeId: {'P001': _markedOneUnverified()},
      );
      final card = cards.single;
      // B 方案标而不拦：两条引文都在展示集合里。
      expect(card.evidence, ['茶楼里人声嘈杂', '长街上灯火稀疏']);
      expect(card.unverifiedEvidence, ['茶楼里人声嘈杂']);
    });

    test('已测、全部 verified ⇒ unverified 为空表（同现状）', () {
      final diagnosis = _diagnosis([
        _syndrome('P001', ['茶楼里人声嘈杂']),
      ]);
      final marked = <String, dynamic>{
        'syndrome_id': 'P001',
        'evidence_verification': [
          {'quote': '茶楼里人声嘈杂', 'verified': true},
        ],
        'unverified_quotes': <String>[],
      };
      final cards = syndromeCardsForDisplay(
        diagnosis,
        markedBySyndromeId: {'P001': marked},
      );
      expect(cards.single.unverifiedEvidence, isEmpty);
      expect(cards.single.evidence, ['茶楼里人声嘈杂']);
    });
  });

  group('DiagnosisSyndromeCard 新字段往返', () {
    test('unverifiedEvidence 往返稳定；空表不落 key', () {
      const card = DiagnosisSyndromeCard(
        syndromeId: 'P001',
        name: '视角跳跃',
        severity: 'L2',
        evidenceCount: 2,
        evidence: ['茶楼里人声嘈杂', '长街上灯火稀疏'],
        unverifiedEvidence: ['茶楼里人声嘈杂'],
      );
      final json = card.toJson();
      expect(json['unverified_evidence'], ['茶楼里人声嘈杂']);

      final back = DiagnosisSyndromeCard.fromJson(json);
      expect(back.unverifiedEvidence, ['茶楼里人声嘈杂']);
      expect(back.toJson(), json, reason: '二次往返幂等');
    });

    test('旧 payload 缺键 ⇒ 空表，显示同现状（不崩、不标灰）', () {
      final old = DiagnosisSyndromeCard.fromJson({
        'syndrome_id': 'P001',
        'name': '视角跳跃',
        'severity': 'L1',
        'evidence_count': 1,
        'evidence': ['茶楼里人声嘈杂'],
      });
      expect(old.unverifiedEvidence, isEmpty);
      final json = old.toJson();
      expect(json.containsKey('unverified_evidence'), isFalse);
    });

    test('camel / snake 双写均接受', () {
      final camel = DiagnosisSyndromeCard.fromJson({
        'syndrome_id': 'P001',
        'name': 'x',
        'severity': 'L1',
        'evidence': ['a'],
        'unverifiedEvidence': ['a'],
      });
      expect(camel.unverifiedEvidence, ['a']);

      final snake = DiagnosisSyndromeCard.fromJson({
        'syndrome_id': 'P001',
        'name': 'x',
        'severity': 'L1',
        'evidence': ['a'],
        'unverified_evidence': ['a'],
      });
      expect(snake.unverifiedEvidence, ['a']);
    });
  });

  group('R4 上下文注入：未核引文不注入', () {
    test('未核引文先剔除，不进装配文本；已核引文保留', () {
      const evidence = SyndromeEvidence(
        evidence: ['茶楼里人声嘈杂', '长街上灯火稀疏'],
        explanation: '示例解释',
        unverifiedEvidence: ['茶楼里人声嘈杂'],
      );
      // 本章正文含已核引文。
      final text = buildEvidenceText(
        {'P001': evidence},
        'P001',
        chapterText: '长街上灯火稀疏，夜色沉下来。',
      );
      expect(text, contains('长街上灯火稀疏'));
      expect(text, isNot(contains('茶楼里人声嘈杂')));
    });

    test('未测（unverified 空表）⇒ 回退现状闸，不额外剔除', () {
      const evidence = SyndromeEvidence(
        evidence: ['茶楼里人声嘈杂', '长街上灯火稀疏'],
        explanation: '示例解释',
      );
      final text = buildEvidenceText(
        {'P001': evidence},
        'P001',
        chapterText: '茶楼里人声嘈杂。',
      );
      expect(text, contains('茶楼里人声嘈杂'));
    });
  });

  group('R1 读侧计数链（SummaryObservationReader）', () {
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

    Future<void> _insertRound({
      required String diagnosisMessageId,
      required int ts,
      required String phenomenon,
      required List<String> evidence,
    }) async {
      await db
          .into(db.diagnosisResults)
          .insert(
            DiagnosisResultsCompanion.insert(
              id: 'diag-$diagnosisMessageId',
              sessionId: sessionId,
              messageId: diagnosisMessageId,
              syndromes: const Value('[]'),
              suggestedActions: const Value('[]'),
              confidence: const Value(0.0),
              timestamp: Value(ts),
              createdAt: Value(ts),
            ),
          );
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: 'obs-$diagnosisMessageId',
              sessionId: sessionId,
              role: 'assistant',
              content: 'fixture',
            ),
          );
      await db
          .into(db.editorObservations)
          .insert(
            EditorObservationsCompanion.insert(
              id: 'obsrow-$diagnosisMessageId',
              sessionId: sessionId,
              messageId: 'obs-$diagnosisMessageId',
              possibleIntent: '表达情绪',
              intentConfidence: 'moderate',
              observations: jsonEncode([
                {
                  'dimension': 'pacing_control',
                  'dimension_name': '节奏控制',
                  'phenomenon': phenomenon,
                  'evidence': evidence,
                  'reader_impact': '节奏偏平',
                  'observation_visibility': 'subtle',
                  'intent_alignment': 'aligned',
                },
              ]),
              overallImpression: '整体有潜力',
              strengths: const Value('[]'),
              timestamp: Value(ts),
              createdAt: Value(ts),
            ),
          );
    }

    test('跨章命中进 crossChapterSourcedCount，不进 unbacked/outline/short', () async {
      await _insertRound(
        diagnosisMessageId: 'd1',
        ts: 100,
        phenomenon: '开头两处呼应，节奏拖沓',
        evidence: ['苏晚在祠堂前哭了整夜'],
      );

      final snap =
          await SummaryObservationReader(
            observationRepo: obsRepo,
            diagnosisRepo: diagRepo,
          ).readRound(
            sessionId: sessionId,
            diagnosisMessageId: 'd1',
            chapterText: _chapter,
            outlineText: _outline,
            otherChaptersText: [_otherChapter],
          );

      expect(snap.crossChapterSourcedCount, 1);
      expect(snap.unbackedCount, 0);
      expect(snap.outlineSourcedCount, 0);
      expect(snap.shortSkippedCount, 0);
    });

    test('本章+跨章混源观察 ⇒ 整组进 crossChapterSourcedCount，不上本章剧情层', () async {
      await _insertRound(
        diagnosisMessageId: 'd1',
        ts: 100,
        phenomenon: '开头两处呼应，节奏拖沓',
        evidence: ['他在巷口停了很久', '苏晚在祠堂前哭了整夜'],
      );

      final snap =
          await SummaryObservationReader(
            observationRepo: obsRepo,
            diagnosisRepo: diagRepo,
          ).readRound(
            sessionId: sessionId,
            diagnosisMessageId: 'd1',
            chapterText: _chapter,
            outlineText: _outline,
            otherChaptersText: [_otherChapter],
          );

      expect(snap.crossChapterSourcedCount, 1);
      expect(snap.unbackedCount, 0);
      expect(snap.outlineSourcedCount, 0);
      expect(snap.shortSkippedCount, 0);
      // 混源组整组判 crossChapter ⇒ 不进本章剧情层卡片集合。
      expect(snap.items, isEmpty);
    });

    test('不传跨章参：同一条引文回退计入 unbacked（旧例零回归）', () async {
      await _insertRound(
        diagnosisMessageId: 'd1',
        ts: 100,
        phenomenon: '开头两处呼应，节奏拖沓',
        evidence: ['苏晚在祠堂前哭了整夜'],
      );

      final snap =
          await SummaryObservationReader(
            observationRepo: obsRepo,
            diagnosisRepo: diagRepo,
          ).readRound(
            sessionId: sessionId,
            diagnosisMessageId: 'd1',
            chapterText: _chapter,
            outlineText: _outline,
          );

      expect(snap.crossChapterSourcedCount, 0);
      expect(snap.unbackedCount, 1);
    });
  });
}
