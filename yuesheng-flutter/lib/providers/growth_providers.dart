// ─────────────────────────────────────────────────────────────
// GrowthStore — 成长页状态管理（用户级全局聚合）
// 复刻 yuesheng-android 成长页状态管理逻辑
//
// 职责：
//   - loadGrowthData：并行加载全局能力画像 + 跨 session 活跃问题 + 最近诊断
//   - 状态：isLoading / profile / activeProblems / diagnosisHistory / error
//
// 全局单例（非 family）：成长页是用户级视图，不需按 ID 隔离
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/database.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_content_stats.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/session_repository.dart';
import '../data/repositories/student_model_repository.dart';
import '../data/repositories/training_result_repository.dart';
import '../services/growth_service.dart';
import '../services/student_profile.dart';
import '../types/display_types.dart';
import '../types/teaching_types.dart';
import 'app_providers.dart';

/// 成长数据服务（用户级全局聚合，批次 51a）
final growthServiceProvider = Provider<GrowthService>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return GrowthService(db);
});

/// 成长页状态（不可变）
class GrowthState {
  final bool isLoading;
  final StudentProfile? profile;
  final List<ActiveProblemView> activeProblems;
  final List<DiagnosisRow> diagnosisHistory;
  // 批次 51c：RN growth-detail 页面四数据源
  final GrowthOverview? overview;
  final BeginnerLevel? beginnerLevel; // P2-10：N 系坐标（由 overview 派生）
  final List<AbilityScore> abilityScores;
  final List<WritingDataPoint> writingCurve;
  final List<SyndromeHistoryEvent> syndromeHistory;
  final WritingStyleProfile? styleProfile; // 批次53c：最新写作风格画像
  final List<SyndromeRecurrence> syndromeRecurrences; // 批次65 B62h：同类症候复发率
  final List<SyndromeTrainingStats> trainingStats; // X-041b：症候-训练通过率聚合（近 30 天）
  // P1-5：跨会话评估历史（按 generatedAt 升序）——能力进步曲线数据源
  final List<EvaluationData> evaluationHistory;
  final int contentChapterCount; // D4 方案 2：非 archived 且正文非空的章节数
  final String? error;

  const GrowthState({
    this.isLoading = true,
    this.profile,
    this.activeProblems = const [],
    this.diagnosisHistory = const [],
    this.overview,
    this.beginnerLevel,
    this.abilityScores = const [],
    this.writingCurve = const [],
    this.syndromeHistory = const [],
    this.styleProfile,
    this.syndromeRecurrences = const [],
    this.trainingStats = const [],
    this.evaluationHistory = const [],
    this.contentChapterCount = 0,
    this.error,
  });

  GrowthState copyWith({
    bool? isLoading,
    StudentProfile? profile,
    List<ActiveProblemView>? activeProblems,
    List<DiagnosisRow>? diagnosisHistory,
    GrowthOverview? overview,
    BeginnerLevel? beginnerLevel,
    List<AbilityScore>? abilityScores,
    List<WritingDataPoint>? writingCurve,
    List<SyndromeHistoryEvent>? syndromeHistory,
    WritingStyleProfile? styleProfile,
    List<SyndromeRecurrence>? syndromeRecurrences,
    List<SyndromeTrainingStats>? trainingStats,
    List<EvaluationData>? evaluationHistory,
    int? contentChapterCount,
    String? error,
    bool clearError = false,
  }) {
    return GrowthState(
      isLoading: isLoading ?? this.isLoading,
      profile: profile ?? this.profile,
      activeProblems: activeProblems ?? this.activeProblems,
      diagnosisHistory: diagnosisHistory ?? this.diagnosisHistory,
      overview: overview ?? this.overview,
      beginnerLevel: beginnerLevel ?? this.beginnerLevel,
      abilityScores: abilityScores ?? this.abilityScores,
      writingCurve: writingCurve ?? this.writingCurve,
      syndromeHistory: syndromeHistory ?? this.syndromeHistory,
      styleProfile: styleProfile ?? this.styleProfile,
      syndromeRecurrences: syndromeRecurrences ?? this.syndromeRecurrences,
      trainingStats: trainingStats ?? this.trainingStats,
      evaluationHistory: evaluationHistory ?? this.evaluationHistory,
      contentChapterCount: contentChapterCount ?? this.contentChapterCount,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 成长页状态管理器 — 全局聚合（sessionId: null）
class GrowthStore extends StateNotifier<GrowthState> {
  final AppDatabase _db;

  /// 是否**已发起过**加载（T-20261201-02 D1-a）。
  ///
  /// 为什么需要这个标志，而不是在 `GrowthState` 上凑判据：
  /// `GrowthState` 构造默认 `isLoading = true`，而 [loadGrowthData] 首行也置
  /// `isLoading = true` ⇒ **「从未加载」与「正在加载」在 state 上结构完全相同**
  /// （`isLoading=true, profile=null, error=null`）。仅凭公共字段无法区分，
  /// 而详情页冷启动兜底必须区分这两者：前者要补一次加载（否则三个直达入口
  /// 永久转圈），后者不得重复请求（11 项 `Future.wait` 会被打两遍）。
  ///
  /// 语义：单调翻转为 true，加载**失败也算发起过** —— 重试是用户显式动作
  /// （详情页 body 内按钮），不在 initState 里替他重试。
  bool _hasRequestedLoad = false;

  /// 只读暴露给详情页冷启动判据（见 `growth_detail_page.dart` initState）。
  bool get hasRequestedLoad => _hasRequestedLoad;

  GrowthStore(this._db) : super(const GrowthState());

  /// 加载成长数据（全局聚合）
  ///
  /// 并行加载十项（批次 51c 对齐 RN growth-detail 四数据源 + 批次65 B62h + X-041b）：
  ///   1. 能力画像（buildStudentContext(sessionId: null) 全局聚合）
  ///   2. 跨 session 活跃问题（listAllActiveProblems）
  ///   3. 最近 10 条诊断历史（跨 session，按 timestamp DESC）
  ///   4. 成长总览（GrowthService.getGrowthOverview）
  ///   5. 能力评分（GrowthService.getAbilityScores）
  ///   6. 写作曲线（GrowthService.getWritingCurve，14 天）
  ///   7. 症候历史（GrowthService.getSyndromeHistory，30 天）
  ///   8. 最新写作风格画像（GrowthService.getLatestStyleProfile）
  ///   9. 同类症候复发率（GrowthService.getSyndromeRecurrences）
  ///   10. 症候-训练通过率聚合（GrowthService.getSyndromeTrainingStats，X-041b）
  Future<void> loadGrowthData() async {
    _hasRequestedLoad = true;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await _loadGrowthDataParallel();
      _applyGrowthResults(results);
    } catch (e) {
      debugPrint('[GrowthStore] loadGrowthData 失败: $e');
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<List<Object?>> _loadGrowthDataParallel() async {
    final diagRepo = DiagnosisRepository(_db);
    final sessionRepo = SessionRepository(_db);
    final studentModelRepo = StudentModelRepository(_db);
    final growthService = GrowthService(_db);
    return Future.wait([
      buildStudentContext(
        diagnosisRepo: diagRepo,
        studentModelRepo: studentModelRepo,
        sessionRepo: sessionRepo,
        sessionId: null,
      ),
      diagRepo.listAllActiveProblems(),
      diagRepo.listRecentDiagnoses(limit: 10),
      growthService.getGrowthOverview(),
      growthService.getAbilityScores(),
      growthService.getWritingCurve(),
      growthService.getSyndromeHistory(),
      growthService.getLatestStyleProfile(),
      growthService.getSyndromeRecurrences(),
      growthService.getSyndromeTrainingStats(),
      AppStateRepository(_db).listAllEvaluationReports(),
      ChapterContentStats(_db).countWithContent(),
    ]);
  }

  void _applyGrowthResults(List<Object?> results) {
    final profileResult = results[0] as ProfileTextResult;
    final activeProblems = results[1] as List<ActiveProblemView>;
    final history = results[2] as List<DiagnosisRow>;
    final overview = results[3] as GrowthOverview;
    final abilityScores = results[4] as List<AbilityScore>;
    final writingCurve = results[5] as List<WritingDataPoint>;
    final syndromeHistory = results[6] as List<SyndromeHistoryEvent>;
    final styleProfile = results[7] as WritingStyleProfile?;
    final syndromeRecurrences = results[8] as List<SyndromeRecurrence>;
    final trainingStats = results[9] as List<SyndromeTrainingStats>;
    final evaluationHistory = results[10] as List<EvaluationData>;
    final contentChapterCount = results[11] as int;
    // 全量重建（此处**不**用 copyWith）：成功路径要一次性覆盖 12 项数据
    // 并把 error 清空——改 copyWith 反而得显式传 12 个参数，漏一个就静默
    // 残留上一次的旧值。error 不传 = 清空，是有意设计（成功即无错误）。
    state = GrowthState(
      isLoading: false,
      profile: profileResult.profile,
      activeProblems: activeProblems,
      diagnosisHistory: history,
      overview: overview,
      beginnerLevel: overview.currentBeginnerLevel,
      abilityScores: abilityScores,
      writingCurve: writingCurve,
      syndromeHistory: syndromeHistory,
      styleProfile: styleProfile,
      syndromeRecurrences: syndromeRecurrences,
      trainingStats: trainingStats,
      evaluationHistory: evaluationHistory,
      contentChapterCount: contentChapterCount,
    );
  }

  /// 批次57：学员纠正最新风格画像（纠错非重写）
  ///
  /// 更新最新一条有 style_profile 的记录后重新加载成长数据。
  Future<void> correctStyleProfile(WritingStyleProfile updated) async {
    await StudentModelRepository(_db).updateLatestStyleProfile(updated);
    await loadGrowthData();
  }
}

/// 全局单例 provider（成长页是用户级视图，不需 family）
final growthStoreProvider = StateNotifierProvider<GrowthStore, GrowthState>((
  ref,
) {
  final db = ref.watch(appDatabaseProvider);
  return GrowthStore(db);
});

/// 成长面刷新信号（T-20261201-02 D1-c）。
///
/// 为什么用显式信号而不是 RouteAware / didPopNext：
/// `StatefulShellRoute.indexedStack`（`router/app_router.dart:353`）保活三个 Tab，
/// 切 Tab **不重跑 `initState`** ⇒ 生命周期钩子在此结构下不可靠。
/// 同一结论已在书架侧验证过（`bookshelfRefreshSignalProvider`，
/// `features/bookshelf/bookshelf_page.dart:127`），本处沿用同一范式。
///
/// 写入侧：训练落库 / 诊断落库 / 风格画像纠正 之后 `state++`。
/// 读取侧：`GrowthPage.build` 内 `ref.listen`，previous != next 时重载。
final growthRefreshSignalProvider = StateProvider<int>((ref) => 0);
