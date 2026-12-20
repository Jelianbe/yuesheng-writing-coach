// ─────────────────────────────────────────────────────────────────────────
// 单一真源护栏：parser / validator 读键必须引用 `DiagnosisFields.*`，
// 不得再出现协议键的裸字面量。注释行与 `///` 文档行剔除后再扫。
// 扫描器自身有元断言：必须真扫到 ≥2 个文件，防路径写错导致空扫恒绿。
// 枚举域交叉牙：`kDiagnosisEnumDomains['blocking_layer']` 的每个 token
// 必须出现在 blocking_layer 字段的 sample 文本里，防空登记。
// ─────────────────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/diagnosis_protocol_spec.dart';

/// 受护栏约束的协议键：裸字面量不得再出现在 parser / validator 源码里。
const Map<String, String> _guardedKeys = {
  'syndrome_id': DiagnosisFields.syndromeId,
  'severity': DiagnosisFields.severity,
  'evidence': DiagnosisFields.evidence,
  'suggested_actions': DiagnosisFields.suggestedActions,
  'confidence': DiagnosisFields.confidence,
  'blocking_layer': DiagnosisFields.blockingLayer,
};

const List<String> _scannedFiles = [
  'lib/services/diagnosis_parser.dart',
  'lib/services/diagnosis_validator.dart',
];

/// 剔除整行 `//` 注释与 `///` 文档行后返回源码（行内注释保留，
/// 受护栏的键以 map 键形式出现，不会藏在注释里）。
String _stripComments(String source) {
  final kept = <String>[];
  for (final line in source.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('//') || trimmed.startsWith('///')) continue;
    kept.add(line);
  }
  return kept.join('\n');
}

void main() {
  group('1 裸协议键字面量扫描', () {
    test('扫描器真扫到 ≥2 个非空文件（防空扫恒绿）', () {
      expect(_scannedFiles.length, greaterThanOrEqualTo(2));
      for (final path in _scannedFiles) {
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: '扫描目标不存在：$path');
        final source = file.readAsStringSync();
        expect(source.trim().length, greaterThan(0), reason: '扫描目标为空：$path');
      }
    });

    test('parser / validator 不出现六个受护栏键的裸字面量', () {
      for (final path in _scannedFiles) {
        final source = _stripComments(File(path).readAsStringSync());
        for (final token in _guardedKeys.keys) {
          final pattern = RegExp('["\']$token["\']');
          final hit = pattern.allMatches(source);
          expect(
            hit,
            isEmpty,
            reason: '$path 仍出现裸字面量 `$token`；应改引用 DiagnosisFields。',
          );
        }
      }
    });
  });

  group('2 常量自身自检', () {
    test('DiagnosisFields 暴露的六个键值与字面量清单逐个相等', () {
      _guardedKeys.forEach((literal, constant) {
        expect(
          constant,
          equals(literal),
          reason: 'DiagnosisFields 常量与字面量 `$literal` 不一致。',
        );
      });
    });

    test('短名别名逐条等于 DiagnosisFields 声明本体', () {
      const aliases = <String, String>{
        kSyndromesKey: DiagnosisFields.syndromes,
        kExcludedKey: DiagnosisFields.excluded,
        kSuggestedActionsKey: DiagnosisFields.suggestedActions,
        kConfidenceKey: DiagnosisFields.confidence,
        kRootCauseAnalysisKey: DiagnosisFields.rootCauseAnalysis,
        kNextFocusKey: DiagnosisFields.nextFocus,
        kTeachingPlanKey: DiagnosisFields.teachingPlan,
        kFeedbackSummaryKey: DiagnosisFields.feedbackSummary,
        kSuggestedPhaseKey: DiagnosisFields.suggestedPhase,
        kBlockingLayerKey: DiagnosisFields.blockingLayer,
        kOverallKey: DiagnosisFields.overall,
        kSyndromeIdKey: DiagnosisFields.syndromeId,
        kNameKey: DiagnosisFields.name,
        kSeverityKey: DiagnosisFields.severity,
        kEvidenceKey: DiagnosisFields.evidence,
        kExplanationKey: DiagnosisFields.explanation,
        kReaderImpactKey: DiagnosisFields.readerImpact,
        kInterventionValueKey: DiagnosisFields.interventionValue,
        kFormFactCountKey: DiagnosisFields.formFactCount,
        kFormStructureKey: DiagnosisFields.formStructure,
        kReasonKey: DiagnosisFields.reason,
        kCurrentTeachingFocusIdKey: DiagnosisFields.currentTeachingFocusId,
        kFocusReasonKey: DiagnosisFields.focusReason,
        kNextStepKey: DiagnosisFields.nextStep,
      };
      aliases.forEach((alias, declaration) {
        expect(
          alias,
          equals(declaration),
          reason: '短名别名与 DiagnosisFields 声明 `$declaration` 不一致。',
        );
      });
    });
  });

  group('3 枚举域交叉牙', () {
    test('blocking_layer 登记域的每个 token 都在 sample 文本里', () {
      final sample = kDiagnosisTopFields
          .firstWhere((f) => f.key == DiagnosisFields.blockingLayer)
          .sample;
      final domain = kDiagnosisEnumDomains[DiagnosisFields.blockingLayer];
      expect(domain, isNotNull);
      for (final token in domain!) {
        expect(
          sample.contains(token),
          isTrue,
          reason: '枚举域 token `$token` 未出现在 blocking_layer sample 文本里。',
        );
      }
    });
  });
}
