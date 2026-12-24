// ─────────────────────────────────────────────────────────────
// DiagnosisTrainingFeedback — 训练轮反馈协作者
//
// T-20261215-04 批 3：从 DiagnosisFlowHandler 真分解抽出（独立类 + 构造注入，
// 行为逐字等价，不改任何逻辑/顺序/文案）。职责：
//   handleTrainingResult（公开入口：解析/回退 + teaching_history 写入 +
//   训练后 FSM 重评估 + 达标卡插入 + training_results 持久化）
//   → _recordTrainingFeedback → _persistTrainingResult /
//   _reevaluateTeachingState → _resolveAndSummarizeMastered
//
// 依赖方向：本文件不 import diagnosis_flow_handler.dart（无环）。
// ─────────────────────────────────────────────────────────────

// ignore_for_file: prefer_initializing_formals

import 'package:writingcoach/contracts/diagnosis_capability.dart'
    show DiagnosisCapability;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart'
    show ActiveProblemView, DiagnosisRepository;
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/teacher_suggestion_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageCallbacks;
import 'package:writingcoach/services/diagnosis_drop_log.dart'
    show TrainingDropTrace;
import 'package:writingcoach/services/mastery_gate.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/training_evaluator.dart'
    show buildEvaluationSummary;
import 'package:writingcoach/services/training_input_builder.dart'
    show ActiveProblemMeta, buildTrainingInputForActiveSyndrome;
import 'package:writingcoach/types/teaching_types.dart';

/// 训练轮反馈协作者（T-20261215-04 批 3 从 [DiagnosisFlowHandler] 抽出）。
class DiagnosisTrainingFeedback {
  final DiagnosisCapability _diagnosis;
  final TeachingStateRepository _stateRepo;
  final StudentModelRepository _studentModelRepo;
  final DiagnosisRepository _diagnosisRepo;
  final MessageInjector _messageInjector;
  final TeacherSuggestionRepository _teacherSuggestionRepo;
  final TrainingResultRepository? _trainingResultRepo;
  final MasteryGate _masteryGate;
  final void Function(String stage, Object error, StackTrace stack) _onSafeRun;

  DiagnosisTrainingFeedback({
    required DiagnosisCapability diagnosis,
    required TeachingStateRepository stateRepo,
    required StudentModelRepository studentModelRepo,
    required DiagnosisRepository diagnosisRepo,
    required MessageInjector messageInjector,
    required TeacherSuggestionRepository teacherSuggestionRepo,
    required TrainingResultRepository? trainingResultRepo,
    required MasteryGate masteryGate,
    required void Function(String stage, Object error, StackTrace stack)
    onSafeRun,
  }) : _diagnosis = diagnosis,
       _stateRepo = stateRepo,
       _studentModelRepo = studentModelRepo,
       _diagnosisRepo = diagnosisRepo,
       _messageInjector = messageInjector,
       _teacherSuggestionRepo = teacherSuggestionRepo,
       _trainingResultRepo = trainingResultRepo,
       _masteryGate = masteryGate,
       _onSafeRun = onSafeRun;

  /// 步骤 11（FEEDBACK）：训练结果解析 + teaching_history 写入 +
  /// 训练后 FSM 重评估 + 达标卡插入 + training_results 持久化。
  ///
  /// 【C130 G13 已知限制】回退判定的结构化字段在判定点不可得：`trainingResult`
  /// 即本函数唯一的结构化源，= _resolveProtocolLayer 对 fullContent 跑的
  /// parseTrainingProtocol(fullContent)?.result。其为 null ⇒ 上游对原始协议块的
  /// 结构化解析已返回 null（无 [YS_TRAINING] 块 / 块存在但 result 非法），此刻
  /// 不存在有效结构化判定；作用域内也无 diagnosis_results 行或原始块文本可借，
  /// 故回退只能读 displayContent，属如实降级。
  /// 粒度局限：displayContent 已剥协议块 ⇒ 回退 _diagnosis.parseTrainingResult
  /// (displayContent) 的 Tier 1（协议块解析）必 null，实际只走 Tier 2 固定关键词
  /// 表做粗粒度子串匹配，读不到模型结构化自述，粒度偏粗、可能与真实判定有偏差。
  /// displayContent 此处仅用于粗粒度回退判定与展示 / 落库，不承载结构化语义。
  /// （回传 fullContent 重解析无增益——上游已解析且同为 null；本批不扩参、
  /// 不改上游协议解析结构。）
  Future<void> handleTrainingResult({
    required String sessionId,
    required TeachingSubphase? currentSubphase,
    required String displayContent,
    required String userContent,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required SendMessageCallbacks callbacks,

    /// ADR-C105 A1：`[YS_TRAINING]` 协议块的模型自主判定（由 fullContent 解析）。
    /// 非 null ⇒ 以模型判定为准；null ⇒ 回退关键词表（见下）。
    required TrainingResult? trainingResult,
    TrainingSelfAssessment? selfAssessment,
    // 关6 排查：原始回复是否含 [YS_TRAINING] 块（只进丢弃日志摘要，不参与判定）
    bool? hadTrainingProtocolBlock,
  }) async {
    if (currentSubphase != TeachingSubphase.feedback) return;

    // ADR-C105 A1：协议优先；协议缺失/非法时回退关键词表。
    // 【C130 G13】回退判定的结构化字段在本点不可得，读 displayContent 为如实降级；
    // 数据可得性与粒度局限详见本函数 doc 注释「G13 已知限制」。
    final resolvedResult =
        trainingResult ?? _diagnosis.parseTrainingResult(displayContent);
    // ★ T-20261202-06 / T-20261205-05：解析不出结果 ≠ 用户没练；原实现直接 return 会把 TH/TR 落库、
    //   training_completed、onTrainingResult 一并静默丢弃，现改为带 reject 码留痕（TrainingDropTrace）。
    if (resolvedResult == null) {
      TrainingDropTrace.record(
        sessionId,
        displayContent,
        hasProtocolBlock: hadTrainingProtocolBlock,
      );
    } else {
      await _recordTrainingFeedback(
        sessionId: sessionId,
        trainingSyndromeId: trainingSyndromeId,
        activeProblems: activeProblems,
        userContent: userContent,
        displayContent: displayContent,
        trainingResult: resolvedResult,
        selfAssessment: selfAssessment,
      );
      callbacks.onTrainingResult?.call(resolvedResult);
    }
    // 防 feedback 残留
    try {
      await _stateRepo.updateSubphase(sessionId, null);
    } catch (e, s) {
      _onSafeRun('训练轮终结重置子阶段失败', e, s);
    }
  }

  /// 训练反馈写入顺序：TH → TR（含本轮自评）→ FSM 重评估。
  Future<void> _recordTrainingFeedback({
    required String sessionId,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required String userContent,
    required String displayContent,
    required TrainingResult trainingResult,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    try {
      if (trainingSyndromeId != null) {
        await _studentModelRepo.appendTeachingHistory(sessionId, {
          'type': 'training',
          'syndromeId': trainingSyndromeId,
          'result': trainingResult.value,
          'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'sessionId': sessionId,
        });
      }
      // X-041c：training_results 落库
      if (_trainingResultRepo != null && trainingSyndromeId != null) {
        await _persistTrainingResult(
          sessionId: sessionId,
          trainingSyndromeId: trainingSyndromeId,
          userContent: userContent,
          displayContent: displayContent,
          trainingResult: trainingResult,
          selfAssessment: selfAssessment,
        );
      }
      if (trainingSyndromeId != null) {
        await _reevaluateTeachingState(
          sessionId: sessionId,
          trainingSyndromeId: trainingSyndromeId,
          activeProblems: activeProblems,
        );
      }
    } catch (e, s) {
      _onSafeRun('训练记录写入失败', e, s);
    }
  }

  /// FSM 重评估 + 达标分支插入阶段总结卡。
  /// G14：activeProblems 是 send 快照；其中已无该症候时不重评估、不插卡。
  Future<void> _reevaluateTeachingState({
    required String sessionId,
    required String trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
  }) async {
    try {
      final problem = activeProblems
          .where((p) => p.syndromeId == trainingSyndromeId)
          .firstOrNull;
      if (problem == null) return;
      final reEvalInput = await buildTrainingInputForActiveSyndrome(
        _studentModelRepo,
        sessionId,
        trainingSyndromeId,
        ActiveProblemMeta(
          currentSeverity: Severity.fromString(problem.severity) ?? Severity.l2,
        ),
        diagnosisRepo: _diagnosisRepo,
      );
      if (reEvalInput == null) return;
      final reEvalSummary = buildEvaluationSummary(
        trainingSyndromeId,
        reEvalInput,
      );
      if (reEvalSummary.teachingState == reEvalInput.teachingState ||
          (reEvalSummary.teachingState == TeachingState.mastered &&
              !await _masteryGate.canMaster(sessionId, trainingSyndromeId))) {
        return;
      }
      await _diagnosisRepo.updateTeachingState(
        sessionId,
        trainingSyndromeId,
        reEvalSummary.teachingState.value,
      );
      if (reEvalSummary.teachingState != TeachingState.mastered) return;
      await _resolveAndSummarizeMastered(
        sessionId: sessionId,
        syndromeId: trainingSyndromeId,
        syndromeName: problem.syndromeName,
        totalCount: reEvalInput.passRateInput.totalCount,
      );
    } catch (e, s) {
      _onSafeRun('重评估失败不阻断主流程', e, s);
    }
  }

  Future<void> _resolveAndSummarizeMastered({
    required String sessionId,
    required String syndromeId,
    required String syndromeName,
    required int totalCount,
  }) async {
    try {
      await _diagnosisRepo.resolveSyndromesBatch(sessionId, [syndromeId]);
    } catch (e, s) {
      _onSafeRun('重评估resolveSyndromesBatch', e, s);
    }
    await _messageInjector.insertPhaseSummaryOnMastered(
      sessionId,
      syndromeId,
      syndromeName,
      totalCount,
    );
  }

  /// 私有 helper：training_results 持久化（带 suggestion 追溯）。
  Future<void> _persistTrainingResult({
    required String sessionId,
    required String trainingSyndromeId,
    required String userContent,
    required String displayContent,
    required TrainingResult trainingResult,
    TrainingSelfAssessment? selfAssessment,
  }) async {
    String? tracedSuggestionId;
    String tracedTaskType = 'rewrite';
    try {
      final latestSuggestion = await _teacherSuggestionRepo
          .getLatestActiveBySyndrome(sessionId, trainingSyndromeId);
      if (latestSuggestion != null) {
        tracedSuggestionId = latestSuggestion.id;
        tracedTaskType = latestSuggestion.taskType;
      }
    } catch (e, s) {
      _onSafeRun('suggestion 追溯失败 fallback', e, s);
    }
    try {
      await _trainingResultRepo!.insertTrainingResult(
        InsertTrainingResultParams(
          sessionId: sessionId,
          syndromeId: trainingSyndromeId,
          suggestionId: tracedSuggestionId,
          taskType: tracedTaskType,
          userContent: userContent,
          result: trainingResult.value,
          feedback: {'displayContent': displayContent},
          selfAssessment: selfAssessment,
        ),
      );
    } catch (e, s) {
      _onSafeRun('training_results 持久化失败', e, s);
    }
  }
}
