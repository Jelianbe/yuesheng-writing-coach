// ─────────────────────────────────────────────────────────────
// RealtimeObservationService — A7 双通道·实时通道服务（批次68 B62j）
//
// 双通道分工（V2.0 §4.1 模型策略）：
//   · 实时通道（本服务，轻 prompt）：写作过程中的轻量编辑观察，
//     低延迟反馈，只跑 Editor 观察，不接 Reviewer/Teacher/全量诊断。
//   · 复盘通道（重）：章末「诊断本章」全量 ChatService（既有，不动）。
//
// 设计：
//   · 复用 callEditorStream（editor-observation skill）做轻 prompt 调用，
//     附加轻量约束 system 消息（表达密度：一次一个点 / 最小示范 / 不代改正文）。
//   · R1 原则：观察结果总是入库（即使 teacher 未触发），便于审计阈值校准。
//   · 失败兜底不抛出：API/解析失败 → observation=null，displayContent 兜底。
//   · 失败留痕（ADR-C88 观测增强）：入库失败（F5）落 error_logs，
//     stage=persist；解析/校验失败由 editor_service 落 stage=parse/hardlimit。
//     用户取消（F3）不落日志。
// ─────────────────────────────────────────────────────────────

import 'package:dio/dio.dart';
import 'package:writingcoach/config/injection_constraints.dart';
import 'package:writingcoach/data/repositories/editor_observation_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/editor_service.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart';

/// 实时通道轻量观察约束（批次68 A7，对齐表达密度规则 + A1 措辞约束）
///
/// R-027：密度/R-009 规则正文引用 [InjectionConstraints] 约束目录单表，
/// 本通道只留特化尾巴（示范 ≤2 句、提问式表达、只定位不代改）。
const String kRealtimeObservationConstraint =
    '''
# 轻量观察约束（实时通道）

本次是写作过程中的轻量观察，追求低延迟、不打断创作流。请遵守：
1. ${InjectionConstraints.densityOnePoint}本通道一次只观察一个最值得提的点；
2. 示范只给最小可感知的一例（不超过 2 句）；
3. ${InjectionConstraints.r009NoWrite}本通道只定位问题与位置，不代改正文；
4. 语气温和，用提问式表达。''';

/// 诊断入口观察约束（整章通道，T-20261210-08 · 舰长 2026-12-10 批）。
///
/// 与 [kRealtimeObservationConstraint] **分叉**：轻观察追求低延迟、一次一个点；
/// 诊断入口一次读一整章，要求每维带一个整章级**可数事实**（次数 / 位置分布 /
/// 跨章呼应），给不出就允许不报，禁止用句子级特征填空。
const String kDiagnosisEntryObservationConstraint = '''
# 整章诊断观察约束

你在做整章诊断观察，输入是一整章正文。
1. 一次读完这一章，按观察维度逐维判断，至少 3 个维度，不强求全覆盖；本章无可判内容的维度允许不报。
2. 每维若给判断，现象句必须带一个可数事实，且只能是三者之一：① 次数（三次 / 两处 / 第五、七章各一次）② 位置分布（开头 / 中段 / 结尾 / 全章 / 每章）③ 跨章呼应（第 N 章……）。
3. 禁止用句子级特征（并列句 / 形容词 / 分段方式 / 句长）填空；给不出可数事实就不写这一维。
4. 只写「现象 + 证据样本（引原文要点，不必整段抄）+ 这种写法通常的效果」，不写判决、不给修改方案。
5. 不报告表达层技术问题（情绪标签 / 句式单一 / 描写堆砌等），那些由诊断系统处理。''';

/// 实时观察结果
class RealtimeObservationResult {
  /// 展示给用户的自然语言内容（去 [YS_EDITOR] 标记）
  final String displayContent;

  /// 结构化编辑观察（解析失败 / 校验失败为 null）
  final EditorResult? observation;

  /// 已入库的 assistant 消息 id（observation 入库的关联键）
  final String? messageId;

  const RealtimeObservationResult({
    required this.displayContent,
    this.observation,
    this.messageId,
  });
}

/// 实时通道观察服务（轻 prompt，只跑 Editor 观察）
class RealtimeObservationService {
  final LlmClient _llmClient;
  final SessionRepository _sessionRepo;
  final EditorObservationRepository _editorObservationRepo;

  RealtimeObservationService({
    required LlmClient llmClient,
    required SessionRepository sessionRepo,
    required EditorObservationRepository editorObservationRepo,
  }) : // 私有字段无法用 initializing formal：this._xxx 为私有名，
       // 跨 library 的调用方（session_providers / 测试）无法以私有名传参。
       // ignore: prefer_initializing_formals
       _llmClient = llmClient,
       // ignore: prefer_initializing_formals
       _sessionRepo = sessionRepo,
       // ignore: prefer_initializing_formals
       _editorObservationRepo = editorObservationRepo;

  /// 对文本做一次轻量编辑观察（实时通道）。
  ///
  /// 流程：轻 prompt 调用（editor-observation skill + 轻量约束）→
  /// displayContent 写为 assistant 消息 → observation 入库（R1）→ 返回结果。
  /// 非取消失败均不抛出：observation=null + 兜底文案（对齐 callEditorStream
  /// 语义）；用户取消（cancelToken.cancel → DioExceptionType.cancel）原样上抛，
  /// 由调用方优雅复位（不写失败文案）。
  Future<RealtimeObservationResult> observe({
    required String sessionId,
    required String text,
    String? targetRefType,
    String? targetRefId,
    void Function(String delta)? onStream,
    CancelToken? cancelToken,
  }) async {
    final editorResult = await callEditorStream(
      _llmClient,
      text,
      onStream ?? (_) {},
      cancelToken: cancelToken,
      extraSystemMessages: [
        ChatMessage(role: 'system', content: kRealtimeObservationConstraint),
      ],
    );

    // displayContent 写为 assistant 消息（observation 入库需 messageId 关联）
    final messageId = await _writeAssistantMessage(sessionId, editorResult);

    // R1：observation 总是入库（解析/校验成功才入；失败不入）
    if (editorResult.observation != null && messageId != null) {
      await _persistObservation(
        sessionId: sessionId,
        messageId: messageId,
        editorResult: editorResult.observation!,
        targetRefType: targetRefType,
        targetRefId: targetRefId,
      );
    }

    return RealtimeObservationResult(
      displayContent: editorResult.displayContent,
      observation: editorResult.observation,
      messageId: messageId,
    );
  }

  /// displayContent 写为 assistant 消息，返回消息 id。
  ///
  /// 兜底文案（LLM 失败）也走此路径，保证用户可见。displayContent
  /// 为空时按解析结果降级：observation 非空 → 结构化摘要；
  /// observation 空 → 明确失败提示（杜绝静默无反馈）。
  ///
  /// ADR-C85：DeepSeek 流式对 editor-observation 请求直接输出
  /// [YS_EDITOR] JSON 块（marker 前无自然语言导语），displayContent 为空
  /// 但 observation 解析成功——若不写消息，观察结果既不可见也无法入库，
  /// 表现为「快速观察点了没反应」。故 displayContent 为空但解析成功时，
  /// 用结构化结果生成可见摘要，保证用户有反馈且 observation 可入库。
  Future<String?> _writeAssistantMessage(
    String sessionId,
    EditorStreamResult editorResult,
  ) async {
    if (editorResult.displayContent.trim().isNotEmpty) {
      return _sessionRepo.addMessage(
        sessionId,
        'assistant',
        editorResult.displayContent,
      );
    }
    final obs = editorResult.observation;
    if (obs == null) {
      // ADR-C85 兜底：displayContent 空 + observation 空（LLM 输出纯 JSON
      // 块但解析/校验失败）→ 写明确提示，杜绝「点了快速观察没反应」的
      // 静默失败（API 错误已有 editor_service 兜底文案，不在此分支）。
      // ADR-C88 观测增强：截断单独成文案——它属「内容不完整」而非「没生成」，
      // 与 error_logs 的 stage=parse + truncated=true 一一对应，免得真机上
      // 把「被 max_tokens 截断」误判成「模型没输出」。
      return _sessionRepo.addMessage(
        sessionId,
        'assistant',
        editorResult.truncated ? '快速观察返回内容被截断，请稍后重试' : '快速观察未生成有效结果，请稍后重试',
      );
    }
    final buffer = StringBuffer('快速观察完成，共 ${obs.observations.length} 个方面：\n');
    for (final o in obs.observations.take(3)) {
      buffer.writeln('· ${o.dimensionName}：${o.phenomenon}');
    }
    if (obs.observations.length > 3) {
      buffer.writeln('…其余已记录');
    }
    return _sessionRepo.addMessage(sessionId, 'assistant', buffer.toString());
  }

  /// observation 入库（R1：观察结果总是入库，便于审计阈值校准）。
  ///
  /// 入库失败降级为留痕（不抛出）：不影响已写入的展示内容，但不再静默吞掉
  /// （ADR-C88 观测增强 F5——此前 error_logs 为零，观察丢失无从查证）。
  Future<void> _persistObservation({
    required String sessionId,
    required String messageId,
    required EditorResult editorResult,
    String? targetRefType,
    String? targetRefId,
  }) async {
    final observations = editorResult.observations;
    try {
      await _editorObservationRepo.insertEditorObservation(
        InsertEditorObservationParams(
          sessionId: sessionId,
          messageId: messageId,
          editorResult: editorResult,
          teacherTriggered: false,
          pronouncedCount: observations
              .where((o) => o.observationVisibility == 'pronounced')
              .length,
          againstCount: observations
              .where((o) => o.intentAlignment == 'against')
              .length,
          targetRefType: targetRefType,
          targetRefId: targetRefId,
        ),
      );
    } catch (e, stack) {
      // 入库失败不影响展示内容，但必须可见（R-028：禁止空 catch）
      _logPersistFailure(
        sessionId: sessionId,
        messageId: messageId,
        count: observations.length,
        error: e,
        stack: stack,
      );
    }
  }
}

/// 入库失败留痕（ADR-C88 观测增强 F5）。
///
/// [stage]=persist 与 editor_service 的 api/parse/hardlimit 并列，
/// 使「观察结果丢了」与「压根没生成」在 error_logs 里可区分。
void _logPersistFailure({
  required String sessionId,
  required String messageId,
  required int count,
  required Object error,
  StackTrace? stack,
}) {
  ErrorHandler.instance.captureError(
    level: 'warn',
    category: 'database',
    message: '快速观察结果入库失败，展示内容不受影响',
    context: {
      'stage': 'persist',
      'sessionId': sessionId,
      'messageId': messageId,
      'observationCount': count,
      'error': '$error',
    },
    stack: stack?.toString(),
  );
}
