// ─────────────────────────────────────────────────────────────
// message_injector_training — 训练评估编排与阶段总结卡支（C1-5 第 3 批下沉）
//
// 从 message_injector.dart 逐字位移：active focus 训练介入级别注入、训练评估
// 上下文（FSM 迁移写回 + 知识库 + few-shot）、mastered 解锁与阶段总结卡插入，
// 以及介入级别修正原因说明各私有 helper。本批只改文件边界：不改行为 / 文案 /
// 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/services/message_injector_diagnosis.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_card_service.dart'
    show PhaseSummaryCardPayload, SyndromeChangeItem, insertPhaseSummaryCard;
import 'package:writingcoach/services/syndrome_skill_levels.dart';
import 'package:writingcoach/services/training_evaluator.dart';
import 'package:writingcoach/services/training_few_shot_library.dart';
import 'package:writingcoach/services/training_input_builder.dart';
import 'package:writingcoach/services/training_knowledge_base.dart';
import 'package:writingcoach/types/teaching_types.dart';

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// 训练编排持有者：接收编排器注入的仓储，承载介入级别、训练上下文与阶段总结卡。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class TrainingOrchestrationSupport {
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;
  final SessionRepository _sessionRepo;
  final MasteryGate _masteryGate;

  TrainingOrchestrationSupport({
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required SessionRepository sessionRepo,
    TrainingResultRepository? trainingResultRepo,
  }) : _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo,
       _sessionRepo = sessionRepo,
       _masteryGate = MasteryGate(trainingResultRepo);

  /// 6 续：active focus problem 不为空时跑 §6.3 (介入 + 训练评估)
  Future<void> evaluateActiveFocusProblem({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required DiagnosisFocusResult focusResult,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    final syndromeId =
        focusResult.activatedFocusId ??
        _pickFocusProblem(activeProblems, null)?.syndromeId;
    if (syndromeId == null) return;
    final focusProblem = _pickFocusProblem(
      activeProblems,
      focusResult.activatedFocusId,
    );
    if (focusProblem == null) return;
    await _injectInterventionLevel(
      sessionId: sessionId,
      focusSyndromeId: syndromeId,
      focusProblem: focusProblem,
      messages: messages,
    );
    await _injectTrainingEvaluationContext(
      sessionId: sessionId,
      currentSubphase: currentSubphase,
      focusSyndromeId: syndromeId,
      focusProblem: focusProblem,
      messages: messages,
      markStage: markStage,
      // D3：复用 arbiter 已算好的 trainingInput（fallback 时为 null，
      // _injectTrainingFsmAndContext 会回退到原 buildTrainingInputForActiveSyndrome
      // 调用——守「字节级一致」边界）
      trainingInput: focusResult.trainingInput,
    );
  }

  /// 6.3 上半段：训练介入级别注入（D3 复发 + 7.2 表现感知）
  Future<void> _injectInterventionLevel({
    required String sessionId,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
  }) async {
    try {
      final performance = await computeTrainingPerformance(
        _studentModelRepo,
        sessionId,
        focusSyndromeId,
      );
      final trainingCount = performance?.totalCount ?? 0;
      final relapse = await _resolveRelapseSignal(focusSyndromeId);
      final currentSeverity =
          Severity.fromString(focusProblem.severity) ?? Severity.l2;
      final intervention = interventionLevelForTrainingCount(
        trainingCount,
        currentSeverity: currentSeverity,
        relapse: relapse,
        performance: performance,
      );
      final adjustmentNote = _buildInterventionAdjustmentNote(
        trainingCount: trainingCount,
        currentSeverity: currentSeverity,
        relapse: relapse,
        performance: performance,
      );
      messages.add(
        ChatMessage(
          role: 'system',
          content: _formatInterventionLevelMessage(
            trainingCount: trainingCount,
            intervention: intervention,
            adjustmentNote: adjustmentNote,
          ),
        ),
      );
    } catch (e, st) {
      _logSafeRun('训练评估注入失败不阻断主流程', e, st);
    }
  }

  /// 6.3 上半段 helper：复发信号查询失败降级 false
  Future<bool> _resolveRelapseSignal(String focusSyndromeId) async {
    try {
      return await _diagnosisRepo.hasResolvedHistory(focusSyndromeId);
    } catch (e, st) {
      _logSafeRun('复发信号查询失败降级 false', e, st);
      return false;
    }
  }

  /// 6.3 上半段 helper：训练介入级别消息内容
  String _formatInterventionLevelMessage({
    required int trainingCount,
    required InterventionLevel intervention,
    required String adjustmentNote,
  }) {
    final adjLine = adjustmentNote.isEmpty ? '' : '$adjustmentNote\n';
    return '# 训练介入级别（逐步撤除脚手架）\n\n'
        '本症候已训练 $trainingCount 次，本轮采用介入级别：'
        '${intervention.value}（${intervention.label}）。'
        '$adjLine'
        '按级别组织训练：\n'
        '- I do：给完整示范参考 + 常见错误提醒 + 自查锚点，让学员先看懂\n'
        '- We do：常见错误提醒 + 自查锚点保留，示范改为引导方向，学员动手写为主\n'
        '- You do：只给自查锚点，不做示范，学员独立练习 + 你来点评\n'
        '（本注入是参考输入，具体执行由你按学员情况判断）';
  }

  /// 7.2（批次16）：介入级别修正原因说明（ADR-C74 K-7 由 chat_service 迁入）。
  ///
  /// D3（复发/L3）或 performance_gate（G1-G5）命中时返回一句说明，
  /// 供介入级别注入消息标注修正原因，帮助 AI 校准教学力度；未命中返回空串。
  /// 规则顺序与 interventionLevelForTrainingCount 完全一致（D3 > G1 > G2 > G3 > 次数 > G4 > G5）。
  String _buildInterventionAdjustmentNote({
    required int trainingCount,
    required Severity currentSeverity,
    required bool relapse,
    required TrainingPerformance? performance,
  }) {
    if (relapse) return '（本轮因复发回退脚手架到 I do）';
    if (currentSeverity == Severity.l3) {
      return '（本轮因严重度 L3 回退脚手架到 I do）';
    }
    if (performance == null) return '';

    final base = trainingCount >= 4
        ? InterventionLevel.youDo
        : trainingCount >= 2
        ? InterventionLevel.weDo
        : InterventionLevel.iDo;

    if (performance.consecutiveFails >= 3) {
      return '（连续 ${performance.consecutiveFails} 次未达标，回退脚手架到 I do）';
    }
    if (performance.passRate < 0.5 && base != InterventionLevel.iDo) {
      final pct = (performance.passRate * 100).round();
      return '（历史达标率 $pct%，回退脚手架一档）';
    }
    if (performance.consecutiveFails >= 2 && base == InterventionLevel.youDo) {
      return '（最近两次未达标，暂不进入独立练习）';
    }

    if (base == InterventionLevel.iDo &&
        performance.totalCount >= 1 &&
        performance.consecutivePasses == performance.totalCount) {
      return '（首次训练即通过，提前进入引导练习）';
    }
    if (base == InterventionLevel.weDo &&
        performance.totalCount >= 2 &&
        performance.consecutivePasses == performance.totalCount) {
      return '（连续训练全部通过，提前进入独立练习）';
    }

    return '';
  }

  /// 6.3 下半段：训练评估上下文（FSM 迁移 + 知识库 + few-shot）
  ///
  /// 调度器：try 包裹两个独立子任务（FSM+context + 知识库+few-shot），
  /// 任一失败不阻断另一。
  Future<void> _injectTrainingEvaluationContext({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    // D3：arbiter 已算好的 trainingInput；fallback 时为 null，
    // 由 _injectTrainingFsmAndContext 重新调 buildTrainingInputForActiveSyndrome
    EvaluationSummaryInput? trainingInput,
  }) async {
    try {
      await _injectTrainingFsmAndContext(
        sessionId: sessionId,
        currentSubphase: currentSubphase,
        focusSyndromeId: focusSyndromeId,
        focusProblem: focusProblem,
        messages: messages,
        trainingInput: trainingInput,
      );
    } catch (e, st) {
      _logSafeRun('训练上下文构建失败不阻断主流程', e, st);
    }
    await _injectTrainingKnowledge(
      focusSyndromeId: focusSyndromeId,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 6.3 子任务 A：buildTrainingInput + FSM 迁移写回 + contextInjection 注入
  ///
  /// D3：若 arbiter 已算好 [trainingInput]（activatedFocusId 路径），直接复用；
  /// 若为 null（fallback syndromeId 路径，activatedFocusId 原为空），回退到
  /// 原始 `buildTrainingInputForActiveSyndrome` 调用——守「字节级一致」边界。
  Future<void> _injectTrainingFsmAndContext({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String focusSyndromeId,
    required ActiveProblemView focusProblem,
    required List<ChatMessage> messages,
    EvaluationSummaryInput? trainingInput,
  }) async {
    final effectiveTrainingInput =
        trainingInput ??
        await buildTrainingInputForActiveSyndrome(
          _studentModelRepo,
          sessionId,
          focusSyndromeId,
          ActiveProblemMeta(
            currentSeverity:
                Severity.fromString(focusProblem.severity) ?? Severity.l2,
          ),
          // v19：传 DiagnosisRepo 让 startingTeachingState 优先读持久化起点
          diagnosisRepo: _diagnosisRepo,
        );
    if (effectiveTrainingInput == null) return;
    final summary = buildEvaluationSummary(
      focusSyndromeId,
      effectiveTrainingInput,
    );
    await _persistFsmTransitionOnMastered(
      sessionId: sessionId,
      focusSyndromeId: focusSyndromeId,
      summary: summary,
      trainingInput: effectiveTrainingInput,
      focusProblem: focusProblem,
      currentSubphase: currentSubphase,
    );
    if (summary.contextInjection.isNotEmpty) {
      messages.add(
        ChatMessage(role: 'system', content: summary.contextInjection),
      );
    }
  }

  /// 6.3 子任务 A 续：FSM 状态机迁移写回 DB（mastered → 立即解锁 + 总结卡）
  Future<void> _persistFsmTransitionOnMastered({
    required String sessionId,
    required String focusSyndromeId,
    required EvaluationSummary summary,
    required EvaluationSummaryInput trainingInput,
    required ActiveProblemView focusProblem,
    required TeachingSubphase? currentSubphase,
  }) async {
    if (summary.teachingState == trainingInput.teachingState) return;
    if (summary.teachingState == TeachingState.mastered &&
        currentSubphase == TeachingSubphase.feedback) {
      return;
    }
    if (summary.teachingState == TeachingState.mastered &&
        !await _masteryGate.canMaster(sessionId, focusSyndromeId)) {
      return;
    }
    try {
      await _diagnosisRepo.updateTeachingState(
        sessionId,
        focusSyndromeId,
        summary.teachingState.value,
      );
      if (summary.teachingState != TeachingState.mastered) return;
      try {
        await _diagnosisRepo.resolveSyndromesBatch(sessionId, [
          focusSyndromeId,
        ]);
      } catch (e, st) {
        _logSafeRun('resolveSyndromesBatch 内层', e, st);
      }
      // B1：达标→解锁同时插入阶段总结卡
      await insertPhaseSummaryOnMastered(
        sessionId,
        focusSyndromeId,
        focusProblem.syndromeName,
        trainingInput.passRateInput.totalCount,
      );
    } catch (e, st) {
      _logSafeRun('FSM updateTeachingState 外层', e, st);
    }
  }

  /// 6.3 子任务 B：注入训练教学知识 + few-shot 借鉴
  Future<void> _injectTrainingKnowledge({
    required String focusSyndromeId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    try {
      final trainingKnowledge = getTrainingContent([focusSyndromeId]);
      if (trainingKnowledge.isNotEmpty) {
        markStage(BudgetStageNames.trainingKnowledge);
        messages.add(ChatMessage(role: 'system', content: trainingKnowledge));
      }
      final fewShot = getTrainingFewShot([focusSyndromeId]);
      if (fewShot.isNotEmpty) {
        messages.add(ChatMessage(role: 'system', content: fewShot));
      }
    } catch (e, st) {
      _logSafeRun('知识库注入失败不阻断主流程', e, st);
    }
  }

  /// 阶段总结卡（B1）：某症候训练达标 mastered 时插入（公开，供外部诊断链路调用）
  ///
  /// 内部仍被 FSM 迁移写回路径调用（聚类 A 跟随 helper），
  /// 同时供 ChatService._handleTrainingResult 暂用（K-9 收尾后改由
  /// DiagnosisFlowHandler 持此引用，本类不再被 ChatService 委派）。
  Future<void> insertPhaseSummaryOnMastered(
    String sessionId,
    String syndromeId,
    String syndromeName,
    int trainingCount,
  ) async {
    try {
      await insertPhaseSummaryCard(
        _sessionRepo,
        sessionId,
        PhaseSummaryCardPayload(
          result: 'passed',
          resolvedSyndromeCount: 1,
          trainingCount: trainingCount,
          trend: 'improving',
          syndromeChanges: [
            SyndromeChangeItem(
              syndromeId: syndromeId,
              syndromeName: syndromeName,
              trend: 'improving',
            ),
          ],
        ),
      );
    } catch (e, st) {
      _logSafeRun('阶段总结卡插入失败不阻断主流程', e, st);
    }
  }

  /// 选取焦点症候对应的 ActiveProblemView
  ActiveProblemView? _pickFocusProblem(
    List<ActiveProblemView> activeProblems,
    String? focusSyndromeId,
  ) {
    if (activeProblems.isEmpty) return null;
    final sid = focusSyndromeId ?? activeProblems.first.syndromeId;
    return activeProblems.where((p) => p.syndromeId == sid).firstOrNull;
  }
}
