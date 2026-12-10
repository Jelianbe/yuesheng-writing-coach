// ─────────────────────────────────────────────────────────────
// DiagnosisObservationCard 往返守恒（2026-12-10 真机 F2 缺陷回归钉）
//
// 缺陷现场：真机上剧情层条目的「[违背意图] / [显著]」整栏空白。根因不是某个
// 渲染条件写错，而是 `toJson()` 的手写白名单比 `fromJson()` 的读侧键表少两键
// （`intent_alignment` / `observation_visibility`）——落库即失、读回空串，
// 全链路一声不响。
//
// 因此本用例**不手抄字段名**：它遍历「全字段夹具」的键，要求 fromJson → toJson
// 后键集相等且逐键原值返回。下次 DTO 再加字段而写侧漏写，夹具补键即红，
// 不靠人记。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart';

/// 全字段夹具：读侧接受的每个键都给非空值。
const Map<String, dynamic> _fullCardFixture = {
  'dimension': 'pacing_control',
  'dimension_name': '节奏控制',
  'phenomenon': '全章 3 处并列罗列都压在开头两段，中段之后再没有成串交代',
  'evidence': <String>['共有三十六条主街、七十二道小巷', '士绅三十七家，商户四百余户'],
  'reader_impact': '这一段拿到的信息与「雨夜来客」无关，推进感被拉平',
  'tier': 'watch',
  'intent_alignment': 'against',
  'observation_visibility': 'pronounced',
};

void main() {
  group('DiagnosisObservationCard 往返守恒', () {
    test('全字段夹具 fromJson → toJson：键集相等且逐键原值', () {
      final out = DiagnosisObservationCard.fromJson(_fullCardFixture).toJson();

      expect(
        out.keys.toSet(),
        _fullCardFixture.keys.toSet(),
        reason: '写侧键表比读侧少 ⇒ 该字段落库即失（F2 pill 整栏空白的根因）',
      );
      for (final entry in _fullCardFixture.entries) {
        expect(out[entry.key], entry.value, reason: '键 ${entry.key} 往返后不守恒');
      }
    });

    test('二次往返稳定：toJson → fromJson → toJson 与首轮逐键相等', () {
      final first = DiagnosisObservationCard.fromJson(
        _fullCardFixture,
      ).toJson();
      final second = DiagnosisObservationCard.fromJson(first).toJson();
      expect(second, first, reason: '第二次往返发生漂移 ⇒ 序列化不是幂等');
    });

    test('空字段不落键（沿用既有往返范式）', () {
      final out = const DiagnosisObservationCard(
        dimension: 'pacing_control',
        dimensionName: '节奏控制',
        phenomenon: '现象句',
        readerImpact: '',
        tier: 'style',
      ).toJson();

      expect(out.containsKey('evidence'), isFalse);
      expect(out.containsKey('reader_impact'), isFalse);
      expect(out.containsKey('intent_alignment'), isFalse);
      expect(out.containsKey('observation_visibility'), isFalse);
      expect(out['tier'], 'style', reason: 'tier 恒落键，不随空值省略');
    });
  });
}
