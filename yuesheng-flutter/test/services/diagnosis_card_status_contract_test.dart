// ─────────────────────────────────────────────────────────────
// 摘要卡 observationStatus 契约（T-20261210-11，「缺失即伪造」第三次同类）
//
// 缺陷现场（2026-12-10 真机 19:04 卡 47b0e5ac）：整章通道 3 条观察全被
// 「可数事实」硬拦，上游落的是 present + 0 条目 + rejectedObservationCount=3；
// 但 `toJson` 只在 absent/unavailable 时落 `observationStatus` 键，`fromJson`
// 见键缺失就按 `itemCount==0` 回推 absent ⇒ 往返一次，整卡退化成「本轮无数据」，
// 详情面板带条数空态（`kDetailPlotRejectedKey`）永不成立。
//
// 本组锁的是**契约**不是某条分支：
//   1. 读侧缺键 / 未知值 ⇒ unknown，**不许**拿 observations 回推状态；
//   2. 写侧恒显式落 key（present 也落），往返不漂移；
//   3. absent 只能上游显式写入，不被推断出来。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';

const Map<String, dynamic> _obsFixture = {
  'dimension': 'pacing_control',
  'dimension_name': '节奏控制',
  'phenomenon': '对话每句独立成段，情绪没落到句子里',
  'evidence': <String>['第 7 段至第 12 段'],
  'reader_impact': '张力落在段间距上',
  'tier': 'style',
};

Map<String, dynamic> _cardJson({
  required bool withStatus,
  required int observationCount,
  int rejected = 0,
  String status = kObservationStatusPresent,
}) => {
  'conclusion': '基本完整',
  'keepCount': 0,
  'watchCount': 0,
  'styleCount': 0,
  'diagnosisId': 'msg-status',
  if (withStatus) 'observationStatus': status,
  if (observationCount > 0)
    'observations': List.generate(observationCount, (_) => _obsFixture),
  if (rejected > 0) 'rejectedObservationCount': rejected,
};

void main() {
  group('读侧：缺键即 unknown（禁止回推）', () {
    test('缺键 + 0 条目 ⇒ unknown，不是 absent', () {
      final payload = DiagnosisSummaryCardPayload.fromJson(
        _cardJson(withStatus: false, observationCount: 0),
      );

      expect(
        payload.observationStatus,
        kObservationStatusUnknown,
        reason: '缺键按 itemCount==0 回推 absent ⇒ 「本轮没观察」是编出来的',
      );
    });

    test('缺键 + 3 条目 ⇒ unknown，不是 present', () {
      final payload = DiagnosisSummaryCardPayload.fromJson(
        _cardJson(withStatus: false, observationCount: 3),
      );

      expect(
        payload.observationStatus,
        kObservationStatusUnknown,
        reason: '缺键按 itemCount>0 回推 present ⇒ 状态由另一个字段值伪造',
      );
      expect(payload.observations, hasLength(3));
    });

    test('值不在契约内（拼错）⇒ unknown，不静默归到任何形态', () {
      final payload = DiagnosisSummaryCardPayload.fromJson(
        _cardJson(withStatus: true, observationCount: 0, status: 'bstent'),
      );

      expect(payload.observationStatus, kObservationStatusUnknown);
    });

    test('显式四值原样返回（不被缺键兜底吞掉）', () {
      for (final status in [
        kObservationStatusPresent,
        kObservationStatusAbsent,
        kObservationStatusUnavailable,
        kObservationStatusUnknown,
      ]) {
        final payload = DiagnosisSummaryCardPayload.fromJson(
          _cardJson(withStatus: true, observationCount: 1, status: status),
        );
        expect(payload.observationStatus, status, reason: '显式 $status 被改写');
      }
    });
  });

  group('写侧：状态恒落 key，往返守恒', () {
    test('present + 0 条目 + rejected=3：落库再读回仍是 present + 3', () {
      // 真机 19:04 卡的形状：有数据（观察行落了）但条目全被硬拦。
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '基本完整',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-status',
        observationStatus: kObservationStatusPresent,
        rejectedObservationCount: 3,
      );

      final out = payload.toJson();
      expect(
        out.containsKey('observationStatus'),
        isTrue,
        reason: 'present 不落 key ⇒ 读回被回推成 absent（条数空态永不成立）',
      );

      final reloaded = DiagnosisSummaryCardPayload.fromJson(out);
      expect(reloaded.observationStatus, kObservationStatusPresent);
      expect(reloaded.rejectedObservationCount, 3);
    });

    test('absent 只来自显式写入：写侧落 absent，读侧原样返回', () {
      const payload = DiagnosisSummaryCardPayload(
        conclusion: '基本完整',
        keepCount: 0,
        watchCount: 0,
        styleCount: 0,
        diagnosisId: 'msg-status',
        observationStatus: kObservationStatusAbsent,
      );

      expect(payload.toJson()['observationStatus'], kObservationStatusAbsent);
      final reloaded = DiagnosisSummaryCardPayload.fromJson(payload.toJson());
      expect(reloaded.observationStatus, kObservationStatusAbsent);
    });

    test('二次往返稳定：unknown 不被洗白成 present / absent', () {
      final first = DiagnosisSummaryCardPayload.fromJson(
        _cardJson(withStatus: false, observationCount: 0),
      );
      final out1 = first.toJson();
      final out2 = DiagnosisSummaryCardPayload.fromJson(out1).toJson();

      expect(out1['observationStatus'], kObservationStatusUnknown);
      expect(out2['observationStatus'], kObservationStatusUnknown);
      expect(out2, out1, reason: '第二次往返漂移 ⇒ 序列化不幂等');
    });

    test('全键卡往返：键集不丢（含 status）', () {
      final out = DiagnosisSummaryCardPayload.fromJson(
        _cardJson(
          withStatus: true,
          observationCount: 1,
          rejected: 2,
          status: kObservationStatusUnavailable,
        ),
      ).toJson();

      expect(out['observationStatus'], kObservationStatusUnavailable);
      expect(out['rejectedObservationCount'], 2);
      expect(out['observations'], hasLength(1));
    });
  });
}
