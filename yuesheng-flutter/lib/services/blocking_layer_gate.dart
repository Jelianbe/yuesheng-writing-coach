// ─────────────────────────────────────────────────────────────
// blocking_layer_gate — 认知层卡点观测 helper（T-20261214-06）
//
// 职责边界：
//   · 仅在诊断长短链 cognitive 分支留痕一条轻量观测（既有 debugPrint 先例）。
//   · 不新增 DB 表/列、不加 messageType、不加模型调用、不改 schemaVersion；
//     认知层的落库闸门分流判定在 diagnosis_flow_handler.dart 内联完成。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;

import '../types/teaching_types.dart' show ParsedDiagnosis;
import 'chat_gates.dart' show shouldTriggerTeacherForDiagnosis;

/// T-20261214-06：卡点层级合法值；`cognitive` 仅限作者对写作的理解本身有偏差，
/// `none` = 本轮未定位卡点层。
const List<String> kBlockingLayers = [
  'cognitive',
  'text',
  'structure',
  'character',
  'plot',
  'none',
];

/// 归一化：合法值原样返回；缺失/非法/非字符串 → `'none'`，不抛、不纠偏。
String normalizeBlockingLayer(Object? raw) =>
    raw is String && kBlockingLayers.contains(raw) ? raw : 'none';

/// 解析顶层 `blocking_layer`：缺失 → none 不记 note；越界/非字符串 → none 并记
/// `blocking_layer_dropped` 观测码，整块不因此被拒。
String parseBlockingLayer(Object? raw, List<String> notes) {
  if (raw != null && !(raw is String && kBlockingLayers.contains(raw))) {
    notes.add('blocking_layer_dropped');
  }
  return normalizeBlockingLayer(raw);
}

/// 是否认知层卡点（闸门判据单一入口）。
bool isCognitiveBlocking(ParsedDiagnosis diagnosis) =>
    diagnosis.blockingLayer == 'cognitive';

/// Teacher 触发门槛：认知层绕过症候数/严重度门槛；其余按既有闸门。
bool teacherGatePasses(ParsedDiagnosis diagnosis) =>
    isCognitiveBlocking(diagnosis) ||
    shouldTriggerTeacherForDiagnosis(diagnosis.syndromes);

/// 短链 directExplain 短路：认知层绕过；其余沿用既有短路。
bool bypassDirectExplain(ParsedDiagnosis diagnosis) =>
    isCognitiveBlocking(diagnosis);

/// 认知层卡点观测：`blocking_layer=cognitive`、`routed=teaching`、会话/消息定位与症候数。
///
/// 沿用既有 `[SafeRun]` / `[AnchorProbe]` 的 debugPrint 先例；观测不落库，
/// 后续如需结构化埋点另立卡评估既有 metrics 钩子。
void recordCognitiveBlocking(
  String sessionId,
  String messageId,
  ParsedDiagnosis diagnosis,
) {
  debugPrint(
    '[BlockingLayer] blocking_layer=cognitive routed=teaching '
    'sessionId=$sessionId messageId=$messageId '
    'syndromeCount=${diagnosis.syndromes.length}',
  );
}

/// 认知层落库分流：认知层只留痕观测、不执行原诊断落库序列；否则执行 [commitSequence]。
/// 序列装配仍在调用方（持有私有仓储 / 引用解析），此处只做闸门分流与观测。
Future<void> commitOrObserveCognitive(
  ParsedDiagnosis diagnosis,
  String sessionId,
  String messageId,
  Future<void> Function() commitSequence,
) async {
  if (isCognitiveBlocking(diagnosis)) {
    recordCognitiveBlocking(sessionId, messageId, diagnosis);
  } else {
    await commitSequence();
  }
}
