import 'dart:convert';

import 'package:writingcoach/contracts/diagnosis_capability.dart';
import 'package:writingcoach/services/diagnosis_parser.dart'
    show kDiagnosisStart, kDiagnosisEnd;
import 'package:writingcoach/types/teaching_types.dart';

/// 诊断块 JSON 二次校验（从 `DiagnosisFlowHandler._validateDiagnosisBlock` 抽出）。
///
/// R-019 真分解：职责 = 「取块文本 → jsonDecode → schema/清洗」，**不含**落库、埋点、
/// 失败记录。抽出后行为逐字不变（原函数体整体迁移，仅参数化依赖）。
///
/// [schemaErrorField] 是回执 §28.5 的治本件：schema 不通过时带出**首个出错字段名**，
/// 由 `DiagnosisFailureTracker.record` 合成 `schema_invalid:<field>` 拒因。此前该路
/// 返回 `diagnosis=null` 而 `rejectReason=null` ⇒ `classifyParseOutcome` 归不了类
/// ⇒ 失败卡 reason 落到 `unknown`（垃圾桶）。注意：`name/severity/evidence/
/// explanation` 四项已从 schema errors 撤下（§29.1），故其畸形不再产生本字段。
({String displayContent, ParsedDiagnosis? diagnosis, String? schemaErrorField})
validateDiagnosisBlock({
  required String fullContent,
  required ParseResult rawParse,
  required String displayContent,
  required ParsedDiagnosis? diagnosis,
  required AttitudeLevel? attitude,
  required DiagnosisCapability diagnosisCapability,
  required void Function(String stage, Object e, StackTrace s)
  onJsonDecodeFailed,
}) {
  if (diagnosis != null) {
    final startIndex = fullContent.indexOf(kDiagnosisStart);
    final endIndex = fullContent.indexOf(
      kDiagnosisEnd,
      startIndex + kDiagnosisStart.length,
    );
    if (startIndex != -1 && endIndex != -1) {
      final jsonStr = fullContent
          .substring(startIndex + kDiagnosisStart.length, endIndex)
          .trim();
      try {
        final rawJson = jsonDecode(jsonStr) as Map<String, dynamic>;
        final validation = diagnosisCapability.validateDiagnosisOutput(
          rawParse.displayContent,
          rawJson,
          attitude: attitude,
        );
        final v = validation.jsonValidation;
        return (
          displayContent: validation.displayContent,
          diagnosis: validation.diagnosis,
          schemaErrorField: v.valid || v.errors.isEmpty
              ? null
              : v.errors.first.field,
        );
      } catch (e, s) {
        onJsonDecodeFailed('JSON 解析失败沿用 rawParse', e, s);
      }
    }
  }
  return (
    displayContent: displayContent,
    diagnosis: diagnosis,
    schemaErrorField: null,
  );
}
