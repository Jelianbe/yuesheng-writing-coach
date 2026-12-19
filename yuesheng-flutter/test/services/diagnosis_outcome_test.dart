// ─────────────────────────────────────────────────────────────
// DiagnosisOutcome 值对象测试（T-20261219-06 · ADR-0023）
//
// 覆盖：四字段 + v=1 往返；坏 stage 拒绝（读回 null，不静默降级）；
// 缺键不合成默认 ok；coverage 底数与 secondary 往返。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_outcome.dart';

DiagnosisOutcome _outcome({
  String stage = DiagnosisOutcomeStage.ok,
  String reasonCode = 'ok',
  bool recoverable = true,
  DiagnosisOutcomeCoverage? coverage,
}) => DiagnosisOutcome(
  stage: stage,
  reasonCode: reasonCode,
  recoverable: recoverable,
  coverage:
      coverage ??
      const DiagnosisOutcomeCoverage(
        chapterChars: 2499,
        attemptedChunks: 6,
        failedChunks: 0,
        syndromeCount: 3,
        observationIssue: null,
        retries: 0,
        secondary: [],
      ),
);

void main() {
  test('四字段 + v=1 序列化往返一致', () {
    final source = _outcome(
      stage: DiagnosisOutcomeStage.chunk,
      reasonCode: 'chunk.chunk_json_invalid',
      coverage: const DiagnosisOutcomeCoverage(
        chapterChars: 2499,
        attemptedChunks: 6,
        failedChunks: 2,
        syndromeCount: 1,
        observationIssue: null,
        retries: 1,
        secondary: ['observe.notes_missing'],
      ),
    );

    final restored = DiagnosisOutcome.fromJson(
      jsonDecode(jsonEncode(source.toJson())) as Map<String, dynamic>,
    );

    expect(restored, isNotNull);
    expect(restored!.stage, DiagnosisOutcomeStage.chunk);
    expect(restored.reasonCode, 'chunk.chunk_json_invalid');
    expect(restored.recoverable, isTrue);
    expect(restored.v, 1);
    expect(restored.coverage.chapterChars, 2499);
    expect(restored.coverage.attemptedChunks, 6);
    expect(restored.coverage.failedChunks, 2);
    expect(restored.coverage.syndromeCount, 1);
    expect(restored.coverage.retries, 1);
    expect(restored.coverage.secondary, ['observe.notes_missing']);
  });

  test('坏 stage 读回 null，不合成默认 ok', () {
    final restored = DiagnosisOutcome.fromJson(<String, dynamic>{
      'stage': 'free_text_stage',
      'reasonCode': 'ok',
      'recoverable': true,
      'coverage': <String, dynamic>{},
    });
    expect(restored, isNull);
  });

  test('缺 reasonCode 读回 null（缺键不伪装成功）', () {
    expect(
      DiagnosisOutcome.fromJson(<String, dynamic>{
        'stage': DiagnosisOutcomeStage.ok,
        'recoverable': true,
      }),
      isNull,
    );
  });

  test('null 输入 / 非对象读回 null（不抛）', () {
    expect(DiagnosisOutcome.fromJson(null), isNull);
    expect(DiagnosisOutcome.fromJson(<String, dynamic>{}), isNull);
  });

  test('coverage 缺键读回默认 0 / null，不抛', () {
    final restored = DiagnosisOutcome.fromJson(<String, dynamic>{
      'stage': DiagnosisOutcomeStage.observe,
      'reasonCode': 'observe.notes_missing',
      'recoverable': true,
    });
    expect(restored, isNotNull);
    expect(restored!.coverage.chapterChars, 0);
    expect(restored.coverage.failedChunks, 0);
    expect(restored.coverage.observationIssue, isNull);
  });

  test('reasonCode 族前缀与 stage 不匹配 ⇒ null（串族不留痕降级）', () {
    // chunk 主因却配 observe 前缀 ⇒ 拒绝
    expect(
      DiagnosisOutcome.fromJson(<String, dynamic>{
        'stage': DiagnosisOutcomeStage.chunk,
        'reasonCode': 'observe.notes_missing',
        'recoverable': true,
      }),
      isNull,
    );
    // ok 只配无前缀 ok，配 parse. 前缀 ⇒ 拒绝
    expect(
      DiagnosisOutcome.fromJson(<String, dynamic>{
        'stage': DiagnosisOutcomeStage.ok,
        'reasonCode': 'parse.notes_missing',
        'recoverable': true,
      }),
      isNull,
    );
    // 合法族前缀往返通过
    final ok = DiagnosisOutcome.fromJson(<String, dynamic>{
      'stage': DiagnosisOutcomeStage.parse,
      'reasonCode': 'parse.notes_missing',
      'recoverable': false,
    });
    expect(ok, isNotNull);
    expect(ok!.stage, DiagnosisOutcomeStage.parse);
  });

  test('retries 缺键读回 null，不合成 0；显式值往返', () {
    final restored = DiagnosisOutcome.fromJson(<String, dynamic>{
      'stage': DiagnosisOutcomeStage.ok,
      'reasonCode': 'ok',
      'recoverable': true,
      'coverage': <String, dynamic>{'retries': 2},
    });
    expect(restored!.coverage.retries, 2);

    final absent = DiagnosisOutcome.fromJson(<String, dynamic>{
      'stage': DiagnosisOutcomeStage.ok,
      'reasonCode': 'ok',
      'recoverable': true,
      'coverage': <String, dynamic>{},
    });
    expect(absent!.coverage.retries, isNull);
  });

  test('封闭 stage 全集只认八个值', () {
    expect(DiagnosisOutcomeStage.all, hasLength(8));
    for (final stage in DiagnosisOutcomeStage.all) {
      expect(DiagnosisOutcomeStage.fromCode(stage), stage);
    }
    expect(DiagnosisOutcomeStage.fromCode(''), isNull);
    expect(DiagnosisOutcomeStage.fromCode(null), isNull);
  });
}
