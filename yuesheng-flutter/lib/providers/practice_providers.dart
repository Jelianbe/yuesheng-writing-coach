// ─────────────────────────────────────────────────────────────
// practice_providers — 练习任务状态管理
// 复刻 yuesheng-android/src/store/practice-store.ts
//
// 状态：
//   - activePracticeTask：当前练习任务（Teacher 建议「开始练习」触发）
//   - trainingResult：最近一次训练结果（passed/partial/failed/null）
//   - isSubmitting：是否提交中（防连点）
//
// 生命周期：
//   startPractice(task) → activePracticeTask = task
//   submitPractice() → 清空任务（结果由 onTrainingResult 回调单独设置）
//   skipPractice() → 清空任务
//   setTrainingResult(r) → 记录结果
//   resetPractice() → 全部清空
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/training_result_repository.dart';
import '../types/teaching_types.dart';
import 'app_providers.dart';

/// 已落库的练习结果（`training_results` 表最近一行，供重进会话水合）。
class PersistedTrainingResult {
  final String id;
  final TrainingResult result;

  const PersistedTrainingResult({required this.id, required this.result});
}

typedef PersistedResultLoader =
    Future<PersistedTrainingResult?> Function(String sessionId);

/// 练习任务
class PracticeTask {
  final String? syndromeId;
  final String? syndromeName;
  final String taskDescription;
  final String taskGoal;
  // P1-6：自选练习的任务类型（rewrite/analyze/compare/generate）与难度（easy/medium/hard）
  // 建议卡快捷开始时透传 AI 建议值；自主练习时来自学员自选。null = 未知/未指定。
  final String? taskType;
  final String? difficulty;

  const PracticeTask({
    this.syndromeId,
    this.syndromeName,
    required this.taskDescription,
    required this.taskGoal,
    this.taskType,
    this.difficulty,
  });
}

/// 练习状态（不可变）
class PracticeState {
  final PracticeTask? activePracticeTask;
  final TrainingResult? trainingResult;
  final bool isSubmitting;

  const PracticeState({
    this.activePracticeTask,
    this.trainingResult,
    this.isSubmitting = false,
  });

  /// copyWith：可空字段用 clearXxx 标志显式清空
  /// （copyWith 传 null 表示「不修改」，无法表达「置空」，与 chat_store 同一惯例）
  PracticeState copyWith({
    PracticeTask? activePracticeTask,
    TrainingResult? trainingResult,
    bool? isSubmitting,
    bool clearActivePracticeTask = false,
    bool clearTrainingResult = false,
  }) {
    return PracticeState(
      activePracticeTask: clearActivePracticeTask
          ? null
          : (activePracticeTask ?? this.activePracticeTask),
      trainingResult: clearTrainingResult
          ? null
          : (trainingResult ?? this.trainingResult),
      isSubmitting: isSubmitting ?? this.isSubmitting,
    );
  }
}

/// 练习状态管理
class PracticeStore extends StateNotifier<PracticeState> {
  PracticeStore({this.persistedLoader}) : super(const PracticeState());

  final PersistedResultLoader? persistedLoader;

  /// 最近一次练习任务（供「再试一次」重新打开）
  PracticeTask? _lastTask;

  /// 已水合过的会话（同会话只水合一次，防每次重建重复查表）
  String? _hydratedSessionId;

  /// 用户已关闭的落库结果 id（同一结果不反复弹；新结果 id 不同自然放行）
  final Set<String> _dismissedPersistedIds = {};

  /// 批 E：从 `training_results` 水合本会话最近一条结果（重进/重启后指示器不丢）。
  ///
  /// 已有进行中任务或内存结果时不覆盖；读失败按「无结果」降级不抛。
  Future<void> hydrateForSession(String sessionId) async {
    if (sessionId.isEmpty || _hydratedSessionId == sessionId) return;
    _hydratedSessionId = sessionId;
    final loader = persistedLoader;
    if (loader == null) return;
    try {
      final persisted = await loader(sessionId);
      if (!mounted || _hydratedSessionId != sessionId) return;
      if (persisted == null ||
          _dismissedPersistedIds.contains(persisted.id) ||
          state.activePracticeTask != null ||
          state.trainingResult != null) {
        return;
      }
      state = state.copyWith(trainingResult: persisted.result);
    } catch (_) {
      // 读失败按「无已落库结果」降级，不打断会话。
    }
  }

  /// 关闭结果指示器：清内存结果，并记住最近一条落库结果 id（重进不再反复弹）。
  Future<void> dismissTrainingResult() async {
    state = state.copyWith(clearTrainingResult: true);
    final sid = _hydratedSessionId;
    final loader = persistedLoader;
    if (sid == null || loader == null) return;
    try {
      final persisted = await loader(sid);
      if (persisted != null) _dismissedPersistedIds.add(persisted.id);
    } catch (_) {
      // 仅影响「重进是否再弹」，失败不阻断关闭动作。
    }
  }

  /// 开始练习：设置活动任务
  void startPractice(PracticeTask task) {
    _lastTask = task;
    state = state.copyWith(
      activePracticeTask: task,
      clearTrainingResult: true,
      isSubmitting: false,
    );
  }

  /// 提交练习：清空活动任务（结果由 onTrainingResult 单独设置）
  void submitPractice() {
    state = state.copyWith(clearActivePracticeTask: true, isSubmitting: false);
  }

  /// 跳过练习：清空活动任务
  void skipPractice() {
    state = state.copyWith(clearActivePracticeTask: true, isSubmitting: false);
  }

  /// 设置训练结果
  ///
  /// **不重置 isSubmitting**（CR-38）：本方法在 LLM 流式回调中触发，
  /// 若顺带把 isSubmitting 清成 false，会在 _handleSend 返回前就把
  /// PracticeTaskCard 的输入框/提交/跳过三处闸门重新打开，用户可重复提交。
  /// 提交态只由 setSubmitting 管理。
  void setTrainingResult(TrainingResult? result) {
    state = state.copyWith(
      trainingResult: result,
      clearTrainingResult: result == null,
    );
  }

  /// 设置提交中状态
  void setSubmitting(bool submitting) {
    state = state.copyWith(isSubmitting: submitting);
  }

  /// 再试一次：重新打开上次练习任务，清空结果（对齐 RN onRetry 语义）
  void retryPractice() {
    final task = _lastTask;
    if (task == null) return;
    state = state.copyWith(
      activePracticeTask: task,
      clearTrainingResult: true,
      isSubmitting: false,
    );
  }

  /// 重置全部练习状态
  void resetPractice() {
    _lastTask = null;
    _hydratedSessionId = null;
    state = const PracticeState();
  }
}

/// 全局练习 store（单例）
final practiceStoreProvider =
    StateNotifierProvider<PracticeStore, PracticeState>((ref) {
      return PracticeStore(
        persistedLoader: (sessionId) async {
          try {
            final db = ref.read(appDatabaseProvider);
            final rows = await TrainingResultRepository(
              db,
            ).queryBySession(sessionId);
            if (rows.isEmpty) return null;
            final result = TrainingResult.fromString(rows.first.result);
            if (result == null) return null;
            return PersistedTrainingResult(id: rows.first.id, result: result);
          } catch (_) {
            return null;
          }
        },
      );
    });
