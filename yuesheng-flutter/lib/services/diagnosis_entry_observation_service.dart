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
import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/services/editor_service.dart';
import 'package:writingcoach/types/editor_observation_types.dart'
    show EditorResult;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/realtime_observation_service.dart'
    show kDiagnosisEntryObservationConstraint, kRealtimeObservationConstraint;
import 'package:writingcoach/services/payloads/diagnosis_summary_card_payload.dart'
    show
        kObservationIssueError,
        kObservationIssueNoMarker,
        kObservationIssueNoSource,
        kObservationIssueTruncated;

/// 入口自动观察结果（测试可断言口径）。
///
/// [skipped] = 未触发模型调用（无仓储 / 无原文 / 同 messageId 已有记录）；
/// [persisted] = 结构化观察已落库；[editorCalls] = 本次实际进入 Editor
/// 模型调用的次数（正常 0 或 1；重复触发被查表短路时为 0）；
/// [issue] = 失败分型（null = 成功或跳过），取值见
/// `kObservationIssueNoMarker / Truncated / Error`。
class DiagnosisEntryObservationOutcome {
  final bool skipped;
  final bool persisted;
  final int editorCalls;
  final String? issue;

  const DiagnosisEntryObservationOutcome({
    required this.skipped,
    required this.persisted,
    required this.editorCalls,
    this.issue,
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
  /// [materialText] 为本轮可观察原文；null / 空白 ⇒ 无从观察，登记
  /// [kObservationIssueNoSource] 尝试记录（摘要卡区分「没取到正文」与
  /// 「取到了但没解析出观察」），不发 Editor 调用。
  /// [forceRerun] 为 `true` 时旁路查表短路、强制重跑一轮（重试链路显式重跑用）；
  /// 默认 `false` 保持 AC3：同 messageId 已有观察 ⇒ 短路，不二次计费。
  Future<DiagnosisEntryObservationOutcome> runOnce({
    required String sessionId,
    required String messageId,
    required String? materialText,
    String? targetRefType,
    String? targetRefId,
    bool forceRerun = false,
  }) async {
    final repo = _observationRepo;
    if (repo == null) return _skipped;
    final text = materialText?.trim() ?? '';
    if (text.isEmpty) return _recordNoSource(repo, sessionId, messageId);

    var editorCalls = 0;
    try {
      // R4 / AC3：触发前先查表。同 messageId 已有观察 ⇒ 短路，不二次计费。
      // forceRerun：重试链路显式重跑，旁路该短路。
      if (!forceRerun) {
        final existing = await repo.getObservationByMessage(messageId);
        if (existing != null) return _skipped;
      }

      final result = await _observe(text);
      editorCalls = 1;
      return _persistObservation(
        repo: repo,
        sessionId: sessionId,
        messageId: messageId,
        result: result,
        editorCalls: editorCalls,
        targetRefType: targetRefType,
        targetRefId: targetRefId,
      );
    } catch (e, stack) {
      _captureFailure(sessionId, messageId, e, stack);
      await repo.recordObservationAttempt(
        sessionId,
        messageId,
        kObservationIssueError,
      );
      return _outcome(
        persisted: false,
        editorCalls: editorCalls,
        issue: kObservationIssueError,
      );
    }
  }

  /// T-20261218-06 AC-2：没取到章正文 ⇒ 记 no_source 尝试、不发模型调用、
  /// 不落 no_marker；摘要卡据此呈现「本轮没取到章正文，剧情观察未跑」。
  /// （R-019 拆出：runOnce 主体 ≤50 行。）
  Future<DiagnosisEntryObservationOutcome> _recordNoSource(
    EditorObservationRepository repo,
    String sessionId,
    String messageId,
  ) async {
    await repo.recordObservationAttempt(
      sessionId,
      messageId,
      kObservationIssueNoSource,
    );
    return _outcome(
      persisted: false,
      editorCalls: 0,
      issue: kObservationIssueNoSource,
    );
  }

  /// 观察结果落库 / 失败分型登记（R-019 拆出：runOnce 主体 ≤50 行）。
  Future<DiagnosisEntryObservationOutcome> _persistObservation({
    required EditorObservationRepository repo,
    required String sessionId,
    required String messageId,
    required EditorStreamResult result,
    required int editorCalls,
    String? targetRefType,
    String? targetRefId,
  }) async {
    final observation = result.observation;
    if (observation == null) {
      final issue = _classifyIssue(result.truncated, result.failureReason);
      await repo.recordObservationAttempt(sessionId, messageId, issue);
      return _outcome(persisted: false, editorCalls: editorCalls, issue: issue);
    }

    await _persist(
      repo: repo,
      sessionId: sessionId,
      messageId: messageId,
      observation: observation,
      targetRefType: targetRefType,
      targetRefId: targetRefId,
    );
    await repo.clearObservationAttempt(sessionId, messageId);
    return _outcome(persisted: true, editorCalls: editorCalls);
  }

  /// 解析失败分型：API/链路异常归 error；截断（块被切半）归 truncated；
  /// 其余（无标记 / JSON 畸形 / schema 不合规）归「格式不合规」。
  String _classifyIssue(bool truncated, String? failureReason) {
    if (failureReason == 'api_error' || failureReason == 'unexpected_error') {
      return kObservationIssueError;
    }
    if (truncated || failureReason == 'truncated') {
      return kObservationIssueTruncated;
    }
    return kObservationIssueNoMarker;
  }

  /// 调一次 Editor 整章观察。
  ///
  /// T-20261210-08：诊断入口**不再复用**轻观察约束（「一次只观察一个点」会把
  /// 整章判断压回句子级），改用 [kDiagnosisEntryObservationConstraint]；
  /// 轻观察通道的 [kRealtimeObservationConstraint] 保持原样不动。
  /// T-20261218-07 AC-5：整章通道用独立预算 [LlmConfig.editorEntryObservationMaxTokens]
  /// （8192；偶发空内容/截断由关思考重发一次兜底）；实时轻通道仍走 8192（不传本常量）。
  Future<EditorStreamResult> _observe(String text) => callEditorStream(
    _llmClient,
    text,
    (_) {},
    extraSystemMessages: [
      ChatMessage(
        role: 'system',
        content: kDiagnosisEntryObservationConstraint,
      ),
    ],
    maxTokens: LlmConfig.editorEntryObservationMaxTokens,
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
      // T-20261210-08：整章通道落库时给无计数的观察记 reject_reason，
      // 供审计面读数（轻观察通道不写该键）。
      markNoCountableFact: true,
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
    String? issue,
  }) => DiagnosisEntryObservationOutcome(
    skipped: false,
    persisted: persisted,
    editorCalls: editorCalls,
    issue: issue,
  );

  static const _skipped = DiagnosisEntryObservationOutcome(
    skipped: true,
    persisted: false,
    editorCalls: 0,
  );
}
