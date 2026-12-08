// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal：
// ignore_for_file: prefer_initializing_formals

// ─────────────────────────────────────────────────────────────
// DiagnosisEntryObservationService — 诊断收尾入口自动轻观察（T-20261207-11）
//
// 纪律（卡面硬口径）：
//   · 只调 Editor 观察链路并落库，**不写任何聊天消息**（不走
//     RealtimeObservationService.observe，避免 _writeAssistantMessage 插
//     assistant 摘要）。
//   · prompt 只复用既有常量（kEditorObservationSkillContent 由
//     callEditorStream 固定附带；轻通道约束复用 kRealtimeObservationConstraint），
//     零新增 prompt 文本。
//   · 失败不阻断诊断：catch 后留痕（R-028 禁止空 catch），不上抛。
//   · 触发前先按 messageId 查表，已有观察 ⇒ 跳过，不二次计费（AC3 / R4）。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/services/editor_service.dart';
import 'package:writingcoach/services/editor_validator.dart' show EditorResult;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/realtime_observation_service.dart'
    show kRealtimeObservationConstraint;

/// 入口自动观察结果（测试可断言口径）。
///
/// [skipped] = 未触发模型调用（无仓储 / 无原文 / 同 messageId 已有记录）；
/// [persisted] = 结构化观察已落库；[editorCalls] = 本次实际进入 Editor
/// 模型调用的次数（正常 0 或 1；重复触发被查表短路时为 0）。
class DiagnosisEntryObservationOutcome {
  final bool skipped;
  final bool persisted;
  final int editorCalls;

  const DiagnosisEntryObservationOutcome({
    required this.skipped,
    required this.persisted,
    required this.editorCalls,
  });
}

/// 诊断入口自动轻观察服务（仓储可空：未装配 ⇒ 跳过，不抛、不阻断主流程）。
class DiagnosisEntryObservationService {
  final LlmClient _llmClient;
  final EditorObservationRepository? _observationRepo;

  DiagnosisEntryObservationService({
    required LlmClient llmClient,
    EditorObservationRepository? observationRepo,
  }) : _llmClient = llmClient,
       _observationRepo = observationRepo;

  /// 跑一次入口轻观察并落库（与本轮诊断绑定同一 [messageId]）。
  ///
  /// [materialText] 为本轮可观察原文；null / 空白 ⇒ 无从观察，跳过。
  Future<DiagnosisEntryObservationOutcome> runOnce({
    required String sessionId,
    required String messageId,
    required String? materialText,
    String? targetRefType,
    String? targetRefId,
  }) async {
    final repo = _observationRepo;
    if (repo == null) return _skipped;

    final text = materialText?.trim() ?? '';
    if (text.isEmpty) return _skipped;

    // AC2 复核修补：查表 / 模型调用 / 落库全部纳入同一 try——任一环节抛错
    // （含 DB 读失败）都不得上抛连累诊断主序列；catch 后留痕、静默跳过。
    var editorCalls = 0;
    try {
      // R4 / AC3：触发前先查表。同 messageId 已有观察 ⇒ 短路，不二次计费。
      final existing = await repo.getObservationByMessage(messageId);
      if (existing != null) return _skipped;

      final observation = (await _observe(text)).observation;
      editorCalls = 1;
      if (observation == null) {
        return _outcome(persisted: false, editorCalls: editorCalls);
      }

      await _persist(
        repo: repo,
        sessionId: sessionId,
        messageId: messageId,
        observation: observation,
        targetRefType: targetRefType,
        targetRefId: targetRefId,
      );
      return _outcome(persisted: true, editorCalls: editorCalls);
    } catch (e, stack) {
      _captureFailure(sessionId, messageId, e, stack);
      return _outcome(persisted: false, editorCalls: editorCalls);
    }
  }

  /// 调一次 Editor 轻观察。prompt 只复用既有常量，零新增文本。
  Future<EditorStreamResult> _observe(String text) => callEditorStream(
    _llmClient,
    text,
    (_) {},
    extraSystemMessages: [
      ChatMessage(role: 'system', content: kRealtimeObservationConstraint),
    ],
  );

  /// 落库。`teacherTriggered: false` —— 入口自动观察不计入教师触发。
  Future<void> _persist({
    required EditorObservationRepository repo,
    required String sessionId,
    required String messageId,
    required EditorResult observation,
    String? targetRefType,
    String? targetRefId,
  }) => repo.insertEditorObservation(
    InsertEditorObservationParams(
      sessionId: sessionId,
      messageId: messageId,
      editorResult: observation,
      teacherTriggered: false,
      pronouncedCount: observation.observations
          .where((o) => o.observationVisibility == 'pronounced')
          .length,
      againstCount: observation.observations
          .where((o) => o.intentAlignment == 'against')
          .length,
      targetRefType: targetRefType,
      targetRefId: targetRefId,
    ),
  );

  /// 失败留痕（AC2 / R3；R-028：禁止空 catch）。
  void _captureFailure(
    String sessionId,
    String messageId,
    Object e,
    StackTrace stack,
  ) {
    ErrorHandler.instance.captureError(
      level: 'warn',
      category: 'api',
      message: '诊断入口自动轻观察失败，已跳过（不阻断诊断）',
      context: {
        'stage': 'entry_observation',
        'sessionId': sessionId,
        'messageId': messageId,
        'error': '$e',
      },
      stack: stack.toString(),
    );
  }

  static DiagnosisEntryObservationOutcome _outcome({
    required bool persisted,
    required int editorCalls,
  }) => DiagnosisEntryObservationOutcome(
    skipped: false,
    persisted: persisted,
    editorCalls: editorCalls,
  );

  static const _skipped = DiagnosisEntryObservationOutcome(
    skipped: true,
    persisted: false,
    editorCalls: 0,
  );
}
