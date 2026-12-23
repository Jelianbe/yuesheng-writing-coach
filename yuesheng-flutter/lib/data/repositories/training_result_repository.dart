// ─────────────────────────────────────────────────────────────
// Training Result Repository
// X-041a P0：训练结果持久化
//
// 真源：PracticeStore.trainingResult 当前仅存内存 state（重启即失）
// 本 repository 把训练尝试结果落到 training_results 表，补全持久化路径
//
// 设计意图：
// - 会话级查询：回看本会话内的所有练习尝试（queryBySession）
// - 症候级追溯：跨会话查某症候的练习历史，供复盘与画像演化（queryBySyndrome）
// - suggestion_id 软关联：删建议 SET NULL 保留训练历史
//
// P0 边界：仅持久化，不接管 PracticeStore 调用链（不破坏现有内存态逻辑）
//
// ★ 2026-10-20 读取链定性（T-20261019-02 / DECISIONS §4-224/§4-225）：
// 本表 = **审计存档表 + mastered 证据门的唯一数据源**；判据计算不走本表
// （teaching_history 是功能轨，判据消费见 training_input_builder）。
// 读取侧只有两类消费者，勿再扩：
//   ① mastered 软门控（MasteryGate，供 EvaluationService / MessageInjector /
//      DiagnosisFlowHandler 三路共用；queryBySyndrome limit:1 取 latest 行）
//   ② 展示旁路（aggregateBySyndrome：成长页通过率 / 收口卡 / 导出 / 焦点卡）
// 列级状态：score 预留未用（insert 零传入，恒 null）· suggestionId 已写待用
// （零读取）· userRating 双存储（生效的是 TH 副本，本列无读取点）·
// getById 公共 API 保留但生产零调用。写入侧唯一生产入口 =
// diagnosis_flow_handler._persistTrainingResult，自评随 InsertTrainingResultParams
// 一次性落库；chat_teaching_controller 不再查询/更新本表，只补 TH userRating。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/contracts/interaction_event_port.dart';
import 'package:writingcoach/contracts/service_ports_registry.dart';
import 'repository_write_guard.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 新增 Training Result 入参
class InsertTrainingResultParams {
  final String sessionId;

  /// 关联建议（可空：无建议触发的自主训练）
  final String? suggestionId;
  final String syndromeId;

  /// 'rewrite' | 'analyze' | 'compare' | 'generate'
  final String taskType;

  /// 用户提交的练习内容
  final String userContent;

  /// 'passed' | 'partial' | 'failed'
  final String result;

  /// AI 评分反馈（nullable，Map → JSON string 落库）
  final Map<String, dynamic>? feedback;

  /// 0.0-1.0 评分（nullable）
  final double? score;

  /// P0-1 自评三维证据（nullable）
  final TrainingSelfAssessment? selfAssessment;

  const InsertTrainingResultParams({
    required this.sessionId,
    this.suggestionId,
    required this.syndromeId,
    required this.taskType,
    required this.userContent,
    required this.result,
    this.feedback,
    this.score,
    this.selfAssessment,
  });
}

class TrainingResultRepository {
  final AppDatabase _db;
  final InteractionEventPort _interactionEvent;
  TrainingResultRepository(this._db, {InteractionEventPort? interactionEvent})
    : _interactionEvent = interactionEvent ?? interactionEventPort;

  /// 新增训练结果记录，返回 id
  ///
  /// 真源：PracticeStore.setTrainingResult 的持久化对应
  Future<String> insertTrainingResult(InsertTrainingResultParams params) =>
      guardRepoWrite('training_result', 'insertTrainingResult', () async {
        final id = generateUuid();
        final now = nowSec();

        await _db
            .into(_db.trainingResults)
            .insert(
              TrainingResultsCompanion.insert(
                id: id,
                sessionId: params.sessionId,
                suggestionId: params.suggestionId == null
                    ? const Value.absent()
                    : Value(params.suggestionId),
                syndromeId: params.syndromeId,
                taskType: params.taskType,
                userContent: params.userContent,
                result: params.result,
                feedbackJson: params.feedback == null
                    ? const Value.absent()
                    : Value(jsonEncode(params.feedback)),
                score: params.score == null
                    ? const Value.absent()
                    : Value(params.score),
                confidenceRating: params.selfAssessment == null
                    ? const Value.absent()
                    : Value(params.selfAssessment!.confidenceRating),
                explanationText: params.selfAssessment == null
                    ? const Value.absent()
                    : Value(params.selfAssessment!.explanationText),
                transferText: params.selfAssessment == null
                    ? const Value.absent()
                    : Value(params.selfAssessment!.transferText),
                // 批1·N2：FSRS 回忆难度自评（'again'|'hard'|'good'|'easy'）
                userRating: params.selfAssessment == null
                    ? const Value.absent()
                    : Value(params.selfAssessment!.userRating),
                createdAt: Value(now),
              ),
            );

        // 0.6.2 外部测量面（T-20261115-02 §closes①）：六步「练」节点。
        // 只传结构化标识（症候 ID / 任务类型 / 是否由建议触发）；
        // **不发 result / score / user_content / feedback** —— §4-120 ④「不替学员打分」
        // 与 §4-513 续「不传正文」双重约束。⇒ 本事件只答「练没练」，不答「练得怎样」。
        _interactionEvent.record(
          eventType: 'training_completed',
          payload: <String, Object?>{
            'syndrome_id': params.syndromeId,
            'task_type': params.taskType,
            'armed_by_suggestion': params.suggestionId != null,
          },
          sessionTag: params.sessionId,
        );

        return id;
      });

  /// 回写自评（P0-1 教学线）：训练轮落库后由 onTrainingResult 回调调用。
  /// 只更新自评三列，不动其他列。
  Future<void> updateSelfAssessment(
    String id,
    TrainingSelfAssessment assessment,
  ) => guardRepoWrite('training_result', 'updateSelfAssessment', () async {
    await (_db.update(
      _db.trainingResults,
    )..where((t) => t.id.equals(id))).write(
      TrainingResultsCompanion(
        confidenceRating: Value(assessment.confidenceRating),
        explanationText: Value(assessment.explanationText),
        transferText: Value(assessment.transferText),
        // 批1·N2：FSRS 回忆难度自评
        userRating: Value(assessment.userRating),
      ),
    );
  });

  /// 会话级查询：本会话所有训练结果，按 created_at 倒序
  ///
  /// 用于卡片回看、复盘面板按会话聚合
  Future<List<TrainingResultRow>> queryBySession(String sessionId) async {
    return (_db.select(_db.trainingResults)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ]))
        .get();
  }

  /// 症候级追溯：跨会话查某症候的练习历史，按 created_at 倒序
  ///
  /// 用于画像演化追踪、长期进步曲线、症候复盘
  /// [limit] 默认 50，避免历史数据过多影响性能
  Future<List<TrainingResultRow>> queryBySyndrome(
    String syndromeId, {
    int limit = 50,
  }) async {
    return (_db.select(_db.trainingResults)
          ..where((t) => t.syndromeId.equals(syndromeId))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc),
          ])
          ..limit(limit))
        .get();
  }

  /// 会话级掌握证据（ADR-0016）：本会话该症候 latest，他会话行不参与判定。
  /// createdAt 秒级，并列时单键排序不稳，加 id 二级 tiebreaker 保证 latest 稳定。
  Future<List<TrainingResultRow>> queryLatestBySessionAndSyndrome(
    String sessionId,
    String syndromeId, {
    int limit = 1,
  }) async {
    return (_db.select(_db.trainingResults)
          ..where(
            (t) =>
                t.sessionId.equals(sessionId) & t.syndromeId.equals(syndromeId),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(t.createdAt),
            (t) => OrderingTerm.desc(t.id),
          ])
          ..limit(limit))
        .get();
  }

  /// 单条查询：按 id 精确定位（用于回写关联）
  Future<TrainingResultRow?> getById(String id) async {
    return (_db.select(
      _db.trainingResults,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 按症候聚合统计训练通过率（X-041b：症候-训练通过率看板数据源）
  ///
  /// SQL 等价：
  ///   SELECT syndrome_id,
  ///          SUM(CASE WHEN result='passed'  THEN 1 ELSE 0 END) AS passed,
  ///          SUM(CASE WHEN result='partial' THEN 1 ELSE 0 END) AS partial,
  ///          SUM(CASE WHEN result='failed'  THEN 1 ELSE 0 END) AS failed
  ///   FROM training_results
  ///   [WHERE created_at >= sinceSec]
  ///   GROUP BY syndrome_id
  ///
  /// [sinceSec] 可选时间窗（unix 秒，含），用于「近 N 天」筛选
  /// 返回值按 total DESC 排序（练习次数多的症候在前）
  Future<List<SyndromeTrainingStats>> aggregateBySyndrome({
    int? sinceSec,
  }) async {
    final passedExpr = CustomExpression<int>(
      "SUM(CASE WHEN result = 'passed' THEN 1 ELSE 0 END)",
    );
    final partialExpr = CustomExpression<int>(
      "SUM(CASE WHEN result = 'partial' THEN 1 ELSE 0 END)",
    );
    final failedExpr = CustomExpression<int>(
      "SUM(CASE WHEN result = 'failed' THEN 1 ELSE 0 END)",
    );
    final totalExpr = CustomExpression<int>("COUNT(*)");

    final stmt = _db.selectOnly(_db.trainingResults)
      ..addColumns([
        _db.trainingResults.syndromeId,
        passedExpr,
        partialExpr,
        failedExpr,
        totalExpr,
      ])
      ..groupBy([_db.trainingResults.syndromeId])
      ..orderBy([OrderingTerm(expression: totalExpr, mode: OrderingMode.desc)]);

    if (sinceSec != null) {
      stmt.where(_db.trainingResults.createdAt.isBiggerOrEqualValue(sinceSec));
    }

    final rows = await stmt.get();
    return rows
        .map(
          (r) => SyndromeTrainingStats(
            syndromeId: r.read(_db.trainingResults.syndromeId)!,
            passed: r.read(passedExpr) ?? 0,
            partial: r.read(partialExpr) ?? 0,
            failed: r.read(failedExpr) ?? 0,
          ),
        )
        .toList();
  }
}

/// 单症候训练通过率统计（X-041b 看板值对象）
///
/// 通过率口径：passed 计 1.0，partial 计 0.5，failed 计 0.0，
/// 总通过率 = (passed + partial*0.5) / total。
/// total=0 时通过率记 0（避免除零）。
class SyndromeTrainingStats {
  final String syndromeId;
  final int passed;
  final int partial;
  final int failed;

  const SyndromeTrainingStats({
    required this.syndromeId,
    required this.passed,
    required this.partial,
    required this.failed,
  });

  int get total => passed + partial + failed;

  /// 通过率 [0.0, 1.0]，passed=1.0 / partial=0.5 / failed=0.0
  double get passRate => total == 0 ? 0.0 : (passed + partial * 0.5) / total;
}
