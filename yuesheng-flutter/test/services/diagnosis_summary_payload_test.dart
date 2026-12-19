// ─────────────────────────────────────────────────────────────
// DiagnosisSummaryCardPayload 序列化往返 + 容错解析测试（批 1）
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/message_card_service.dart';

DiagnosisObservationCard _observation({
  String tier = 'style',
  String phenomenon = '节奏偏平',
}) => DiagnosisObservationCard(
  dimension: 'pacing_control',
  dimensionName: '节奏控制',
  phenomenon: phenomenon,
  evidence: const ['前半段推进较慢'],
  readerImpact: '容易让人觉得平淡',
  tier: tier,
);

DiagnosisSummaryCardPayload _buildPayload({
  String? advice,
  String? reviewNote,
}) => DiagnosisSummaryCardPayload(
  conclusion: '基本完整',
  keepCount: 2,
  watchCount: 1,
  styleCount: 3,
  diagnosisId: 'msg-1',
  syndromes: const [
    DiagnosisSyndromeCard(
      syndromeId: 'P001',
      name: '概述代替呈现',
      severity: 'L2',
      evidenceCount: 1,
      evidence: ['这段直接交代结论'],
      readerImpact: '读者没有被说服的过程',
    ),
  ],
  observations: [
    _observation(tier: 'keep'),
    _observation(tier: 'watch', phenomenon: '冲突偏弱'),
  ],
  advice: advice,
  reviewNote: reviewNote,
);

void main() {
  group('round-trip', () {
    test('toJson → fromJson 字段逐值一致', () {
      final payload = _buildPayload(
        advice: '先把冲突点立住',
        reviewNote: '本章可判项 6 条，其中 2 条整章复核不成立',
      );
      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(payload.toJson())) as Map<String, dynamic>,
      );

      expect(restored.conclusion, '基本完整');
      expect(restored.keepCount, 2);
      expect(restored.watchCount, 1);
      expect(restored.styleCount, 3);
      expect(restored.diagnosisId, 'msg-1');
      expect(restored.syndromes.length, 1);
      expect(restored.syndromes.first.name, '概述代替呈现');
      expect(restored.observations.length, 2);
      expect(restored.observations.first.dimensionName, '节奏控制');
      expect(restored.advice, '先把冲突点立住');
      expect(restored.reviewNote, '本章可判项 6 条，其中 2 条整章复核不成立');
    });
  });

  group('容错解析', () {
    test('空对象 → 计数 0、列表空、advice null，不抛异常', () {
      final payload = DiagnosisSummaryCardPayload.fromJson(const {});

      expect(payload.conclusion, '');
      expect(payload.keepCount, 0);
      expect(payload.watchCount, 0);
      expect(payload.styleCount, 0);
      expect(payload.diagnosisId, '');
      expect(payload.syndromes, isEmpty);
      expect(payload.observations, isEmpty);
      expect(payload.advice, isNull);
    });

    test('观察条目 camel / snake 双写键均可读', () {
      final raw = {
        'dimension': 'plot_mechanics',
        'dimension_name': '情节机制',
        'dimensionName': '情节机制',
        'phenomenon': '伏笔回收仓促',
        'evidence': ['结尾处一笔带过'],
        'reader_impact': '转折显得突兀',
        'readerImpact': '转折显得突兀',
        'tier': 'watch',
      };
      final obs = DiagnosisObservationCard.fromJson(raw);

      expect(obs.dimension, 'plot_mechanics');
      expect(obs.dimensionName, '情节机制');
      expect(obs.readerImpact, '转折显得突兀');
      expect(obs.tier, 'watch');
    });
  });

  group('空值不落 key（往返稳定）', () {
    test('advice 为 null 时不写 advice 键', () {
      final json = _buildPayload().toJson();
      expect(json.containsKey('advice'), isFalse);
    });

    test('chapterTitle 为空 / null 时不落 key；非空往返一致', () {
      final empty = _buildPayload().toJson();
      expect(empty.containsKey('chapterTitle'), isFalse);

      final titled = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        chapterTitle: '  第三章  ',
      );
      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(titled.toJson())) as Map<String, dynamic>,
      );
      expect(restored.chapterTitle, '第三章');
    });

    test('discovery 原样往返（configured + 未归类条目）', () {
      final payload = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        discovery: const DiscoverySectionCard(
          configured: true,
          unclassified: [
            DiscoveryNoteCard(reason: '伏笔未回收', anchorQuotes: ['结尾一笔带过']),
          ],
        ),
      );
      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(payload.toJson())) as Map<String, dynamic>,
      );
      expect(restored.discovery?.configured, isTrue);
      expect(restored.discovery?.unclassified.single.reason, '伏笔未回收');
    });

    test('observations / syndromes 为空列表时不写对应键', () {
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '本次未发现显著问题',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
      );
      final json = payload.toJson();
      expect(json.containsKey('observations'), isFalse);
      expect(json.containsKey('syndromes'), isFalse);
    });

    test('非空 advice 落 key；空串归一为 null', () {
      final withAdvice = _buildPayload(advice: '  ').toJson();
      expect(withAdvice.containsKey('advice'), isFalse);

      final restored = DiagnosisSummaryCardPayload.fromJson({'advice': ''});
      expect(restored.advice, isNull);
    });

    test('reviewNote 为 null 不写 key；空串归一为 null', () {
      final json = _buildPayload().toJson();
      expect(json.containsKey('reviewNote'), isFalse);

      final restored = DiagnosisSummaryCardPayload.fromJson({'reviewNote': ''});
      expect(restored.reviewNote, isNull);

      final withNote = _buildPayload(reviewNote: '  本次可判项偏少（2 条）  ').toJson();
      expect(withNote['reviewNote'], '本次可判项偏少（2 条）');
    });
  });

  group('G7 outlineSourcedCount 审计通道（只存不上屏）', () {
    test('>0 ⇒ JSON 落 outlineSourcedCount 键且值相等，往返复原', () {
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        outlineSourcedCount: 2,
      );

      final json = payload.toJson();
      expect(json['outlineSourcedCount'], 2);

      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(restored.outlineSourcedCount, 2);
    });

    test('==0 ⇒ 键不落；缺键读回默认 0（既有口径）', () {
      final json = const DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
      ).toJson();

      expect(json.containsKey('outlineSourcedCount'), isFalse);
      expect(DiagnosisSummaryCardPayload.fromJson(json).outlineSourcedCount, 0);
    });

    test('装配面透传不漏：snapshot.outlineSourcedCount 进 payload（builder）', () {
      final builder = File(
        'lib/services/diagnosis_summary_payload_builder.dart',
      ).readAsStringSync();
      expect(
        builder.contains('outlineSourcedCount: snapshot.outlineSourcedCount'),
        isTrue,
        reason: '摘要卡装配漏传 outlineSourcedCount ⇒ 审计数落库即失',
      );
    });

    test('handler 接线面：大纲材料传到 readRound 的 outlineText（G8）', () {
      final handler = File(
        'lib/services/diagnosis_flow_handler.dart',
      ).readAsStringSync();
      expect(
        handler.contains('outlineText: outlineMaterial'),
        isTrue,
        reason: '大纲材料未接到 readRound ⇒ outlineSourcedCount 恒 0',
      );
      expect(
        handler.contains('_outlineMaterialReader.read'),
        isTrue,
        reason: '缺少大纲材料读取接缝',
      );
    });
  });

  group('失败分型读数（T-20261218-06 AC-2）', () {
    test('no_source 与 no_marker 两分支 issue 往返读数不同', () {
      final noSource = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-nosource',
        observationStatus: kObservationStatusUnavailable,
        observationIssue: kObservationIssueNoSource,
      );
      final noMarker = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-nomarker',
        observationStatus: kObservationStatusUnavailable,
        observationIssue: kObservationIssueNoMarker,
      );

      final restoredSource = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(noSource.toJson())) as Map<String, dynamic>,
      );
      final restoredMarker = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(noMarker.toJson())) as Map<String, dynamic>,
      );

      expect(restoredSource.observationIssue, kObservationIssueNoSource);
      expect(restoredMarker.observationIssue, kObservationIssueNoMarker);
      expect(
        restoredSource.observationIssue,
        isNot(restoredMarker.observationIssue),
      );
    });

    test('no_source 占位文案独立于 no_marker 占位文案', () {
      expect(kPlotObservationNoSourcePlaceholder, '本轮没取到章正文，剧情观察未跑');
      expect(
        kPlotObservationNoSourcePlaceholder,
        isNot(kPlotObservationNoMarkerPlaceholder),
      );
    });
  });

  group('R-027 failedChunks 部分失败计数（只增不改）', () {
    test('>0 ⇒ JSON 落 failedChunks 键且往返复原', () {
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
        failedChunks: 2,
      );

      final json = payload.toJson();
      expect(json['failedChunks'], 2);

      final restored = DiagnosisSummaryCardPayload.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
      );
      expect(restored.failedChunks, 2);
    });

    test('==0 ⇒ 键不落；缺键 / 老 payload 读回默认 0', () {
      final json = const DiagnosisSummaryCardPayload(
        conclusion: '',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: '',
      ).toJson();

      expect(json.containsKey('failedChunks'), isFalse);
      expect(DiagnosisSummaryCardPayload.fromJson(json).failedChunks, 0);
      // 老 payload（无该键）容错读回 0
      expect(DiagnosisSummaryCardPayload.fromJson(const {}).failedChunks, 0);
    });
  });
}
