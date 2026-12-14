// ─────────────────────────────────────────────────────────────
// DiagnosisRepository — 诊断结果 + 活跃问题 DAO
// 复刻 yuesheng-android/src/db/dao/diagnosis-dao.ts
// 包含：诊断落库、活跃问题 CRUD、症候解决/确认/驳回
// ─────────────────────────────────────────────────────────────

import 'dart:convert';
import 'package:drift/drift.dart';
import '../database/database.dart';
import '../database/utils.dart';
import '../../services/decode_guard.dart';
import '../../services/diagnosis_run_store.dart';
import '../../services/evidence_confidence.dart';
import '../../services/manuscript_scope.dart';
import '../../services/syndrome_recurrence.dart';
import '../../services/syndrome_registry.dart';
import '../../services/teaching_state_cache.dart';
// 治理续批第二批（2026-10-20 · R-027 批准）：形态两要素的归一化函数
// （normalizeFormFactCount / normalizeFormStructure）。
import '../../types/teaching_types.dart';
import 'diagnosis_input.dart';
import 'repository_write_guard.dart';

// 入参 2026-12-11 拆出（理由见 diagnosis_input.dart 头注释）；既有 import 点不改。
export 'diagnosis_input.dart';

/// 活跃问题视图（复刻 listActiveProblems 返回类型）
class ActiveProblemView {
  final String syndromeId;
  final String syndromeName;
  final String severity;
  final String confirmationStatus;
  final String? teachingState; // v19 教学状态机持久化
  final int? confirmedAt;

  /// Evidence confidence (Part B); weak + unconfirmed -> excluded from teaching injection/focus.
  final double? evidenceConfidence;

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态要素 (a) —— 成段事实条数。
  /// null = 无形态证据（存量行 / 非量形式症候）⇒ 资格闸 v2 按 v1 行为处理。
  final int? formFactCount;

  /// ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态要素 (b) —— 结构标记。
  final String? formStructure;

  ActiveProblemView({
    required this.syndromeId,
    required this.syndromeName,
    required this.severity,
    required this.confirmationStatus,
    this.teachingState,
    this.confirmedAt,
    this.evidenceConfidence,
    this.formFactCount,
    this.formStructure,
  });
}

/// 症候扁平条目（复刻 SyndromeFlatEntry）
class SyndromeFlatEntry {
  final String syndromeId;
  final String syndromeName;
  final String severity;
  final int timestamp;
  final String sessionId;
  SyndromeFlatEntry({
    required this.syndromeId,
    required this.syndromeName,
    required this.severity,
    required this.timestamp,
    required this.sessionId,
  });
}

class DiagnosisRepository {
  final AppDatabase _db;
  DiagnosisRepository(this._db);

  // ════════════ 诊断结果 ════════════

  /// 落库诊断结果 + 状态联动（事务原子）
  /// 复刻 commitDiagnosis(result)
  /// 步骤：
  ///   0. replace（仅 confirmed 路径）：同 session + 同章的旧 confirmed 行
  ///      **标 status='replaced'（不删行）**，再插本轮全量症候；教学轮
  ///      （pending）不标行、不套 replace。旧行保留给读数面（效果追踪 / 归组
  ///      / 观察窗口），面板与计数只看「当前有效行」。
  ///   1. INSERT diagnosis_results（本轮全量症候，confirmed 路径不再做 NO_OP 压制）
  ///   2. UPSERT active_problem（全部症候）
  ///   3. UPDATE sessions.diagnosis_summary（重算 total/resolved + top_syndromes）
  ///   4. UPDATE chapters.last_diagnosed_at（仅章节引用时）
  ///
  /// 注意：阶段迁移校验（validatePhaseTransition）在 service 层做，
  ///       DAO 只负责落库，不做业务校验。
  ///
  /// 口径（2026-12-12 裁 1 后）：diagnosis_results 由「每轮 append 一行」改为
  /// 「同 session + 同章作用域内 replace」，replace 的实现是**把旧 confirmed 行
  /// 标 status='replaced'，不 DELETE**——同章连跑 N 次，库里有 N 行（1 有效 +
  /// N-1 旧行），「当前有效行」进面板/计数，旧行只给读数面（效果追踪
  /// `calculateEffectiveness`、归组 stable/oneOff、观察窗口起点）。
  /// 删行会把「改稿后有没有好转」的历史碾掉，故不删。章标识取
  /// input.fingerprint?.chapterHash；其为 null 的 legacy 退化路径不标旧行、
  /// 只全量写（不许把 null 当相等去标别章行）。跨章行严格不在 replace 范围。
  /// schema、rawSyndromeIdsOf 取值与上屏条数逻辑未动。
  Future<String> commitDiagnosis(
    DiagnosisInput input,
  ) => guardRepoWrite('diagnosis', 'commitDiagnosis', () async {
    final id = generateUuid();
    final now = nowSec();

    // 0. replace（仅 confirmed 路径）：同 session + 同章的旧 confirmed 行先标
    // status='replaced'（不删行），再插本轮全量症候。教学轮（isTeachingRound）
    // 写 pending：不标旧行、不套 replace。
    final targetStatus = input.isTeachingRound ? 'pending' : 'confirmed';

    await _db.transaction(() async {
      if (targetStatus == 'confirmed') {
        final chapterHash = input.fingerprint?.chapterHash;
        // chapterHash 非 null：按 session + 章等值把旧 confirmed 行标 replaced，
        // 跨章行不碰。chapterHash 为 null 的 legacy 退化路径不标旧行、只全量写——
        // 不许把 null 当相等去标别章行。
        if (chapterHash != null) {
          await (_db.update(_db.diagnosisResults)..where(
                (t) =>
                    t.sessionId.equals(input.sessionId) &
                    t.status.equals('confirmed') &
                    t.chapterHash.equals(chapterHash),
              ))
              .write(
                const DiagnosisResultsCompanion(status: Value('replaced')),
              );
        }
      }

      // 1. INSERT diagnosis_results（本轮全量症候；confirmed 路径不再做 NO_OP 压制）
      await _db
          .into(_db.diagnosisResults)
          .insert(
            DiagnosisResultsCompanion.insert(
              id: id,
              sessionId: input.sessionId,
              messageId: input.messageId,
              syndromes: Value(jsonEncode(input.syndromes)),
              suggestedActions: Value(jsonEncode(input.suggestedActions)),
              rootCauseAnalysis: Value(input.rootCauseAnalysis),
              nextFocus: Value(input.nextFocus),
              feedbackSummary: Value(input.feedbackSummary),
              confidence: Value(input.confidence),
              teachingProgress: Value(
                input.teachingProgress != null
                    ? jsonEncode(input.teachingProgress)
                    : null,
              ),
              targetRefType: Value(input.targetRefType),
              targetRefId: Value(input.targetRefId),
              timestamp: Value(now),
              createdAt: Value(now),
              currentTeachingFocusId: Value(input.currentTeachingFocusId),
              focusReason: Value(input.focusReason),
              status: Value(targetStatus),
              // ADR-0012（v50）：轮次级排除记录落 JSON 文本列。
              // 空列表写 '[]'（与 syndromes/suggestedActions 同形态）；
              // B4：本字段绝不进 active_problems UPSERT 循环（:208-288 只遍历
              // input.syndromes）。
              excludedJson: Value(
                jsonEncode(input.excluded.map((e) => e.toJson()).toList()),
              ),
              // v52：归因键（可选；未给 ⇒ NULL）+ 原始症候 id（存/读两端见
              // `services/diagnosis_run_store.dart`）。
              chapterHash: Value(input.fingerprint?.chapterHash),
              promptVersion: Value(input.fingerprint?.promptVersion),
              ruleVersion: Value(input.fingerprint?.ruleVersion),
              modelId: Value(input.fingerprint?.modelId),
              temperatureTier: Value(input.fingerprint?.temperatureTier),
              rawSyndromeIds: Value(rawSyndromeIdsOf(input.syndromes)),
            ),
          );

      // C126 §2.3：新正式诊断（confirmed）落库后，裁决同 session 旧 pending 行终态。
      // 教学轮（写 pending）不触发；pending 行互相不升级。
      if (targetStatus == 'confirmed') {
        await _resolvePendingLifecycle(input.sessionId, input.syndromes);
      }

      // 2. UPSERT active_problem（不复活已 resolved 的症候）
      // 2.0 evidence confidence (Part B): prior occurrence counts per syndrome
      final occurrenceCount = await _countSyndromeOccurrences(input.syndromes);
      for (final syndrome in input.syndromes) {
        final syndromeId = syndrome['syndrome_id'] as String? ?? '';
        final syndromeName = syndrome['name'] as String? ?? '';
        final severity = syndrome['severity'] as String? ?? 'L2';
        // ★ 治理续批第二批（2026-10-20 · R-027 批准）：形态两要素从 raw map 读取。
        // 键名与 Syndrome.toJson() 一致（snake_case）；越界/缺省 ⇒ null。
        // ⚠️ latest-wins 语义：本轮无形态字段即写 NULL **清除**旧值
        //    （与 severity 同语义——本轮诊断出的状态即当前真相）。
        final formFactCount = normalizeFormFactCount(
          syndrome['form_fact_count'],
        );
        final formStructure = normalizeFormStructure(
          syndrome['form_structure'],
        );
        final evidenceConfidence = _evidenceConfidenceFor(
          syndrome,
          occurrenceCount,
        );

        // 查现有 active_problem
        final existing =
            await (_db.select(_db.activeProblems)..where(
                  (t) =>
                      t.sessionId.equals(input.sessionId) &
                      t.syndromeId.equals(syndromeId),
                ))
                .getSingleOrNull();

        if (existing != null && existing.status == 'resolved') {
          // 不复活已解决的症候
          continue;
        }

        if (existing != null) {
          // UPDATE（保留 confirmation_status、teaching_state，不重置）
          // 批次5（5.3）：v20 起更新 updated_at
          await (_db.update(
            _db.activeProblems,
          )..where((t) => t.id.equals(existing.id))).write(
            ActiveProblemsCompanion(
              syndromeName: Value(syndromeName),
              severity: Value(severity),
              status: const Value('active'),
              evidenceConfidence: Value(evidenceConfidence),
              // 治理续批第二批：latest-wins（本轮无形态字段 ⇒ 写 NULL 清除）。
              formFactCount: Value(formFactCount),
              formStructure: Value(formStructure),
              updatedAt: Value(nowSec()),
            ),
          );
        } else {
          // INSERT
          // v19 决策：teaching_state 保持 NULL（不在 INSERT 时初始化 'identified'）
          // 理由：
          //  - 首次诊断前可能已有 teaching_history 画像记录（批次44逻辑），
          //    若初始化 'identified' 会把 startingTeachingState 锁死在 identified，
          //    导致画像推断出的 in_progress/consolidating 无法成为 FSM 起点。
          //  - 正确语义：teaching_state 仅存 FSM 输出，首次评估由
          //    training_input_builder._inferStartingState 按画像推断起点，
          //    然后若 FSM 迁移发生（summary.teachingState != 推断起点）再写入持久化。
          await _db
              .into(_db.activeProblems)
              .insert(
                ActiveProblemsCompanion.insert(
                  id: generateUuid(),
                  sessionId: input.sessionId,
                  syndromeId: syndromeId,
                  syndromeName: Value(syndromeName),
                  severity: Value(severity),
                  status: const Value('active'),
                  confirmationStatus: const Value('suspected'),
                  evidenceConfidence: Value(evidenceConfidence),
                  // 治理续批第二批：形态两要素（INSERT 首行即写入）。
                  formFactCount: Value(formFactCount),
                  formStructure: Value(formStructure),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              );
        }
      }

      // 3. UPDATE sessions.diagnosis_summary
      await _updateDiagnosisSummary(input.sessionId);

      // 4. UPDATE chapters.last_diagnosed_at（仅章节引用时）
      if (input.targetRefType == 'chapter' && input.targetRefId != null) {
        await (_db.update(
          _db.chapters,
        )..where((t) => t.id.equals(input.targetRefId!))).write(
          ChaptersCompanion(lastDiagnosedAt: Value(now), updatedAt: Value(now)),
        );
      }

      return id;
    });

    // 批次54：新诊断落库后失效会话级 teaching state 缓存（DiagnosisCard 复用，
    // 保证滚动重建读到的是最新画像）
    invalidateTeachingStates(input.sessionId);
    return id;
  });

  /// 获取最新一条**当前有效**诊断（status != 'replaced'）。
  /// 复刻 getLatestDiagnosis(sessionId)
  Future<DiagnosisRow?> getLatestDiagnosis(String sessionId) async {
    return (_db.select(_db.diagnosisResults)
          ..where(
            (t) =>
                t.sessionId.equals(sessionId) & t.status.isNotValue('replaced'),
          )
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ])
          ..limit(1))
        .getSingleOrNull();
  }

  /// G-17 旁路：最新有效诊断的症候原始条目（口径同 [_parseSyndromes]；无行 ⇒ 空表）。
  Future<List<Map<String, dynamic>>> latestSyndromeMaps(
    String sessionId,
  ) async {
    final row = await getLatestDiagnosis(sessionId);
    return row == null ? const [] : _parseSyndromes(row.syndromes);
  }

  /// 列出**当前有效**诊断历史（按 timestamp DESC；status=='replaced' 的行
  /// 不进本列表）。
  ///
  /// ★ 有效行过滤只在本仓储实现一处（[listAllDiagnosisHistory] 是唯一的
  /// 「含 replaced」入口）：面板 / 计数 / 成长页 / 收口卡一律走这里；
  /// 效果追踪、同指纹归组、观察窗口需要历史，显式走全量入口。
  Future<List<DiagnosisRow>> listDiagnosisHistory(String sessionId) async {
    return _listDiagnosisHistory(sessionId, includeReplaced: false);
  }

  /// 列出**全部**诊断历史（含 status=='replaced' 的旧行，按 timestamp DESC）。
  ///
  /// 只给读数面用：calculateEffectiveness（要上一次的严重度）、groupDiagnoses
  /// （stable/oneOff 要同指纹多轮）、summary_observation_reader 的轮次窗口起点。
  Future<List<DiagnosisRow>> listAllDiagnosisHistory(String sessionId) async {
    return _listDiagnosisHistory(sessionId, includeReplaced: true);
  }

  Future<List<DiagnosisRow>> _listDiagnosisHistory(
    String sessionId, {
    required bool includeReplaced,
  }) async {
    return (_db.select(_db.diagnosisResults)
          ..where(
            (t) => includeReplaced
                ? t.sessionId.equals(sessionId)
                : t.sessionId.equals(sessionId) &
                      t.status.isNotValue('replaced'),
          )
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ]))
        .get();
  }

  /// 跨 session 获取最近 N 条诊断（按 timestamp DESC）
  /// 用于成长页用户级视图（不限定 sessionId）
  Future<List<DiagnosisRow>> listRecentDiagnoses({int limit = 10}) async {
    return (_db.select(_db.diagnosisResults)
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ])
          ..limit(limit))
        .get();
  }

  /// 获取所有完整诊断记录（跨会话，含 syndromes JSON / feedbackSummary / confidence 等全字段）
  /// T-09 教学档案导出专用：返回 DiagnosisRow 列表，时间升序（旧→新）
  /// 与 getAllDiagnoses 区别：后者返回扁平症候条目（每症候一行），本方法返回完整诊断行
  Future<List<DiagnosisRow>> getAllDiagnosisRows({String? sessionId}) async {
    final query = _db.select(_db.diagnosisResults);
    if (sessionId != null) {
      query.where((t) => t.sessionId.equals(sessionId));
    }
    query.orderBy([
      (t) => OrderingTerm(expression: t.timestamp, mode: OrderingMode.asc),
    ]);
    return query.get();
  }

  /// 获取所有诊断的扁平症候条目（跨会话）
  /// 复刻 getAllDiagnoses(sessionId?)
  /// 注意：时间升序（ASC，旧→新）——对齐 RN 真源 ORDER BY timestamp ASC。
  /// computeSyndromeProfile 依赖正序（latestSeverity=last 取最新、computeTrend 最近窗口在末尾）。
  /// 批次 45 修复：原实现 DESC（新→旧）导致画像聚合 latestSeverity/趋势错位（last 取到最旧）。
  Future<List<SyndromeFlatEntry>> getAllDiagnoses({
    String? sessionId,
    Set<String>? sessionIds,
  }) async {
    final query = _db.select(_db.diagnosisResults);
    if (sessionIds != null) {
      query.where((t) => t.sessionId.isIn(sessionIds));
    } else if (sessionId != null) {
      query.where((t) => t.sessionId.equals(sessionId));
    }
    query.orderBy([
      (t) => OrderingTerm(expression: t.timestamp, mode: OrderingMode.asc),
    ]);
    final rows = await query.get();

    final entries = <SyndromeFlatEntry>[];
    for (final row in rows) {
      final syndromes = _parseSyndromes(row.syndromes);
      for (final s in syndromes) {
        entries.add(
          SyndromeFlatEntry(
            syndromeId: s['syndrome_id'] as String? ?? '',
            syndromeName: s['name'] as String? ?? '',
            severity: s['severity'] as String? ?? 'L2',
            timestamp: row.timestamp,
            sessionId: row.sessionId,
          ),
        );
      }
    }
    return entries;
  }

  /// G15：按 syndromeId 累计「正式诊断次数」——统计/画像侧诊断次数的唯一口径。
  ///
  /// 口径归属（B 组裁定 G15）：诊断次数一律以 diagnosis_results 为准；
  /// teaching_history（[StudentModelRepository.appendTeachingHistory]）仅作历史
  /// 流水，**不再承担次数统计语义**。
  ///
  /// 2026-12-12 replace 口径：同 session + 同章作用域内旧 confirmed 行在事务内
  /// 删除、只留本轮一行（不再是 append-only 多行流水）。本方法逐行聚合 confirmed
  /// 行内 syndromes——同章复现只计本轮一行，次数不再随连跑轮次累加。
  /// 只聚合 status='confirmed'（权威正式诊断）：pending（教学轮反问）/ replaced
  /// 未确认结论不计入，对齐 C126 growth 页 queryDiagnosisTotal。
  Future<Map<String, int>> countConfirmedDiagnosesBySyndrome(
    String sessionId,
  ) async {
    final rows =
        await (_db.select(_db.diagnosisResults)..where(
              (t) =>
                  t.sessionId.equals(sessionId) & t.status.equals('confirmed'),
            ))
            .get();
    final counts = <String, int>{};
    for (final row in rows) {
      for (final s in _parseSyndromes(row.syndromes)) {
        final sid = s['syndrome_id'] as String? ?? '';
        if (sid.isEmpty) continue;
        counts[sid] = (counts[sid] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// 获取最新教学焦点
  /// 复刻 getLatestTeachingFocus(sessionId)
  Future<String?> getLatestTeachingFocus(String sessionId) async {
    final latest = await getLatestDiagnosis(sessionId);
    return latest?.currentTeachingFocusId;
  }

  // ════════════ 活跃问题 ════════════

  /// 列出会话的活跃问题
  /// 复刻 listActiveProblems(sessionId)
  /// Count prior occurrences of each syndrome_id across sessions (Part B recurrence).
  Future<Map<String, int>> _countSyndromeOccurrences(
    List<Map<String, dynamic>> syndromes,
  ) async {
    final ids = syndromes
        .map((s) => s['syndrome_id'] as String?)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    final counts = <String, int>{};
    if (ids.isEmpty) return counts;
    final rows = await (_db.select(
      _db.activeProblems,
    )..where((t) => t.syndromeId.isIn(ids) & t.removedAt.isNull())).get();
    for (final r in rows) {
      counts[r.syndromeId] = (counts[r.syndromeId] ?? 0) + 1;
    }
    return counts;
  }

  /// Compute evidence confidence for a syndrome (Part B).
  /// Returns null when there is no evidence (unknown -> not gated), so legacy
  /// fixtures without evidence stay included. Only explicit weak evidence gets gated.
  double? _evidenceConfidenceFor(
    Map<String, dynamic> syndrome,
    Map<String, int> occurrenceCount,
  ) {
    final raw = syndrome['evidence'];
    List<String> evidence = const [];
    if (raw is List) {
      evidence = raw.map((e) => e is String ? e : e.toString()).toList();
    } else if (raw is String && raw.trim().isNotEmpty) {
      evidence = [raw];
    }
    if (evidence.isEmpty) return null;
    final sid = syndrome['syndrome_id'] as String? ?? '';
    return computeEvidenceConfidence(
      evidence: evidence,
      recurrenceOccurrences: (occurrenceCount[sid] ?? 0) + 1,
    );
  }

  Future<List<ActiveProblemView>> listActiveProblems(String sessionId) async {
    final rows =
        await (_db.select(_db.activeProblems)..where(
              (t) =>
                  t.sessionId.equals(sessionId) &
                  t.status.equals('active') &
                  t.removedAt.isNull() &
                  (t.evidenceConfidence.isNull() |
                      t.evidenceConfidence.isBiggerOrEqualValue(
                        kWeakEvidenceConfidence,
                      ) |
                      t.confirmationStatus.equals('confirmed')),
            ))
            .get();
    return rows
        .map(
          (r) => ActiveProblemView(
            syndromeId: r.syndromeId,
            // D-W1：注册表按 id 反查 name（v46 存量 id/name 可能错配）
            syndromeName: syndromeNameOf(r.syndromeId) ?? r.syndromeName,
            severity: r.severity,
            confirmationStatus: r.confirmationStatus,
            teachingState: r.teachingState,
            evidenceConfidence: r.evidenceConfidence,
            confirmedAt: r.confirmedAt,
            formFactCount: r.formFactCount,
            formStructure: r.formStructure,
          ),
        )
        .toList();
  }

  /// A4 ③类（T-20261016-05）：会话内被学员驳回的**活跃**症候——人裁冲突
  /// 判据的「驳回过」事实源（口径 `DECISIONS §4-201` 项 4）。
  ///
  /// 与 [listActiveProblems]（注入面消费，带证据把握度过滤）不同：本方法
  /// **零过滤**——只要 confirmation_status='rejected' 这一事实；ignored /
  /// suspected / confirmed 不在结果内（ignored 无主动信号，口径明文不计）。
  /// 仅取 status='active'：已 resolved 的驳回症候张力已消（毕业路径），
  /// 不算未决冲突。跨 session 不串（session_id 等值条件）。
  Future<List<ActiveProblemView>> listRejectedProblems(String sessionId) async {
    final rows =
        await (_db.select(_db.activeProblems)..where(
              (t) =>
                  t.sessionId.equals(sessionId) &
                  t.status.equals('active') &
                  t.removedAt.isNull() &
                  t.confirmationStatus.equals('rejected'),
            ))
            .get();
    return rows
        .map(
          (r) => ActiveProblemView(
            syndromeId: r.syndromeId,
            // D-W1：注册表按 id 反查 name（与 listActiveProblems 同一口径）
            syndromeName: syndromeNameOf(r.syndromeId) ?? r.syndromeName,
            severity: r.severity,
            confirmationStatus: r.confirmationStatus,
            teachingState: r.teachingState,
            evidenceConfidence: r.evidenceConfidence,
            confirmedAt: r.confirmedAt,
            formFactCount: r.formFactCount,
            formStructure: r.formStructure,
          ),
        )
        .toList();
  }

  /// 跨 session 聚合所有活跃问题（group by syndrome_id，取最新严重度）
  /// 用于成长页用户级视图
  ///
  /// 策略：
  ///   1. SELECT * WHERE status='active' ORDER BY created_at DESC
  ///   2. Dart 层 group by syndrome_id（保留最新一条，因已按 created_at DESC）
  ///   3. 按 severity DESC 排序（L3 > L2 > L1）
  Future<List<ActiveProblemView>> listAllActiveProblems() async {
    final rows =
        await (_db.select(_db.activeProblems)
              ..where((t) => t.status.equals('active') & t.removedAt.isNull())
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.createdAt,
                  mode: OrderingMode.desc,
                ),
              ]))
            .get();

    return _groupActiveProblems(rows);
  }

  /// 批量解决症候（resolved_at 的唯一写入入口）
  /// 复刻 resolveSyndromesBatch(sessionId, syndromeIds, resolvedAt?)
  /// 单一 Owner 原则：只有此方法写 resolved_at
  Future<int> resolveSyndromesBatch(
    String sessionId,
    List<String> syndromeIds, {
    int? resolvedAt,
  }) => guardRepoWrite('diagnosis', 'resolveSyndromesBatch', () async {
    final resolved = resolvedAt ?? nowSec();
    final count =
        await (_db.update(_db.activeProblems)..where(
              (t) =>
                  t.sessionId.equals(sessionId) &
                  t.syndromeId.isIn(syndromeIds) &
                  t.status.equals('active'),
            ))
            .write(
              ActiveProblemsCompanion(
                status: const Value('resolved'),
                resolvedAt: Value(resolved),
                updatedAt: Value(resolved),
              ),
            );

    // 重算 diagnosis_summary
    await _updateDiagnosisSummary(sessionId);
    return count;
  });

  /// 解决单个症候
  /// 复刻 resolveProblem(sessionId, syndromeId)
  Future<void> resolveProblem(String sessionId, String syndromeId) async {
    await resolveSyndromesBatch(sessionId, [syndromeId]);
  }

  /// E-1：同类症候复发聚合（跨会话，只读）。
  ///
  /// 数据源即本仓储 Owner 的 active_problem 表；实现委托共享查询
  /// [querySyndromeRecurrences]，与成长页（GrowthService）共用同一聚合。
  /// 评估链路经此取「复诊」数据，使复发语义在训练反馈时刻可见。
  Future<List<SyndromeRecurrence>> getSyndromeRecurrences() =>
      querySyndromeRecurrences(_db);

  // ════════════ 书籍级聚合（批次 A：书籍级成长叙事）════════════
  //
  // 三层成长叙事的中间层：章节级（这次谈什么）/ **书籍级（这本书学到
  // 什么）** / 全库级（我是个怎样的写作者）。本区块提供中间层的读路径。
  //
  // 会话范围一律经 [collectManuscriptSessionIds] 取并集——与详情页
  // 「相关对话」Tab 同一真源。**不得**改为 `sessions.manuscript_id` 单条件
  // 直查：存量数据中可能存在 manuscript_id 为空、仅靠 session_reference
  // 归属的会话，单条件直查会让「Tab 显示 3 条、成长统计只算 1 条」。

  /// 列出本书全部诊断行（时间升序，旧→新）。
  ///
  /// 无相关会话（含作品不存在 / 尚无诊断）时返回空列表，不抛异常。
  Future<List<DiagnosisRow>> listDiagnosesForManuscript(
    String manuscriptId,
  ) async {
    final ids = await collectManuscriptSessionIds(_db, manuscriptId);
    if (ids.isEmpty) return const [];
    return (_db.select(_db.diagnosisResults)
          ..where((t) => t.sessionId.isIn(ids))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.asc),
          ]))
        .get();
  }

  /// 跨会话聚合**本书**的活跃问题（group by syndrome_id，取最新严重度）。
  ///
  /// 语义与 [listAllActiveProblems] 一致，仅把范围收敛到本书；两方法共用
  /// [_groupActiveProblems]，避免同语义双实现。
  Future<List<ActiveProblemView>> listActiveProblemsForManuscript(
    String manuscriptId,
  ) async {
    final ids = await collectManuscriptSessionIds(_db, manuscriptId);
    if (ids.isEmpty) return const [];
    final rows =
        await (_db.select(_db.activeProblems)
              ..where(
                (t) =>
                    t.status.equals('active') &
                    t.removedAt.isNull() &
                    t.sessionId.isIn(ids),
              )
              ..orderBy([
                (t) => OrderingTerm(
                  expression: t.createdAt,
                  mode: OrderingMode.desc,
                ),
              ]))
            .get();
    return _groupActiveProblems(rows);
  }

  /// **本书**同类症候复发聚合（只读）。
  ///
  /// 复用 [querySyndromeRecurrences] 的聚合实现与「复发」语义，只把范围
  /// 收敛到本书的会话——聚合逻辑保持单一真源（见 syndrome_recurrence.dart
  /// 头部注释）。无相关会话时返回空列表（由共享查询短路）。
  Future<List<SyndromeRecurrence>> getSyndromeRecurrencesForManuscript(
    String manuscriptId,
  ) async {
    final ids = await collectManuscriptSessionIds(_db, manuscriptId);
    return querySyndromeRecurrences(_db, sessionIds: ids);
  }

  /// 批次75：移除单个活跃问题条目（ADR-0021 · v53 起软移除）。
  ///
  /// 移除 ≠ 完成（resolveProblem 置 resolved 留历史）：移除 = 打 `removed_at` 标记，
  /// 行保留、`status` 仍 active、不写 `resolved_at`，读侧按 `removed_at IS NULL` 过滤。
  /// UPSERT 复活判定：UPDATE 分支不清空 `removed_at`，行仍被过滤排除；是否重置
  /// `removed_at` 属待复核项（ADR-0021 §五.A），本批不改。
  Future<void> removeProblem(String sessionId, String syndromeId) =>
      guardRepoWrite('diagnosis', 'removeProblem', () async {
        await (_db.update(_db.activeProblems)..where(
              (t) =>
                  t.sessionId.equals(sessionId) &
                  t.syndromeId.equals(syndromeId),
            ))
            .write(ActiveProblemsCompanion(removedAt: Value(nowSec())));
        await _updateDiagnosisSummary(sessionId);
      });

  /// 本会话内 `status='resolved'` 的症候 id 集（收口卡 gone 判据）。
  /// 本会话内 `status='resolved'` 的症候 id 集（收口卡 gone 判据）。
  Future<Set<String>> resolvedSyndromeIds(String sessionId) =>
      _syndromeIds(sessionId, false);

  /// v53 / ADR-0021：本会话内**已被移除**的症候 id 集（`removed_at` 非空，唯一写入口
  /// [removeProblem]）。`removed_at` 一经写入，诊断路径不得清除；恢复走 `T-20261214-01`。
  Future<Set<String>> removedSyndromeIds(String sessionId) =>
      _syndromeIds(sessionId, true);

  Future<Set<String>> _syndromeIds(String sessionId, bool removedOnly) async {
    final q = _db.select(_db.activeProblems)
      ..where((t) => t.sessionId.equals(sessionId) & _pick(t, removedOnly));
    return (await q.get()).map((r) => r.syndromeId).toSet();
  }

  Expression<bool> _pick($ActiveProblemsTable t, bool removedOnly) =>
      removedOnly ? t.removedAt.isNotNull() : t.status.equals('resolved');

  /// M6 修复：跨 session 聚合已解决的症候（迁移环节源数据）
  /// 查 status='resolved' 的记录，按 syndrome_id 去重取最新
  ///
  /// ★ W-41（2026-10-20）：**生产与测试均零调用**（全仓仅本定义处命中）。
  /// 原定消费方 = 「已解决症候」迁移环节，该环节未接线。处置 = 保留为预留，
  /// 引用「迁移环节读已解决症候」前必须先把消费方接上。
  Future<List<ActiveProblemView>> listAllResolvedProblems() async {
    final rows = await (_db.select(
      _db.activeProblems,
    )..where((t) => t.status.equals('resolved'))).get();
    final grouped = <String, ActiveProblem>{};
    for (final r in rows) {
      final existing = grouped[r.syndromeId];
      if (existing == null ||
          (r.resolvedAt ?? 0) > (existing.resolvedAt ?? 0)) {
        grouped[r.syndromeId] = r;
      }
    }
    return grouped.values
        .map(
          (r) => ActiveProblemView(
            syndromeId: r.syndromeId,
            // D-W1：注册表按 id 反查 name（v46 存量 id/name 可能错配）
            syndromeName: syndromeNameOf(r.syndromeId) ?? r.syndromeName,
            severity: r.severity,
            confirmationStatus: r.confirmationStatus,
            teachingState: r.teachingState,
            evidenceConfidence: r.evidenceConfidence,
            confirmedAt: r.confirmedAt,
            formFactCount: r.formFactCount,
            formStructure: r.formStructure,
          ),
        )
        .toList();
  }

  /// D3（批次8）：该症候是否曾毕业（存在任意 status='resolved' 记录）——跨 session 复发信号。
  ///
  /// 配合 D1 永久毕业制：同 (session, syndrome) 的 resolved 症候不会被 UPSERT 复活，
  /// 故「当前 active + 存在历史 resolved」⇒ 本轮诊断是跨 session 复发，介入级别应回退脚手架。
  Future<bool> hasResolvedHistory(String syndromeId) async {
    final row =
        await (_db.select(_db.activeProblems)
              ..where(
                (t) =>
                    t.status.equals('resolved') &
                    t.syndromeId.equals(syndromeId),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// 确认诊断（升级 confirmation_status + 可能升级 severity）
  /// 复刻 confirmDiagnosis(sessionId, syndromeId, syndromeName, severity)
  Future<void> confirmDiagnosis(
    String sessionId,
    String syndromeId,
    String syndromeName,
    String severity,
  ) => guardRepoWrite('diagnosis', 'confirmDiagnosis', () async {
    final now = nowSec();
    // CASE WHEN severity < ? THEN ? ELSE severity END
    // 注意：字符串比较 L1<L2<L3 恰好成立
    await (_db.update(_db.activeProblems)..where(
          (t) =>
              t.sessionId.equals(sessionId) & t.syndromeId.equals(syndromeId),
        ))
        .write(
          ActiveProblemsCompanion(
            syndromeName: Value(syndromeName),
            confirmationStatus: const Value('confirmed'),
            confirmedAt: Value(now),
            updatedAt: Value(now),
          ),
        );

    // severity 升级（字符串比较 L1<L2<L3 恰好成立）
    await _db.customStatement(
      'UPDATE active_problem SET severity = CASE WHEN severity < ? THEN ? ELSE severity END WHERE session_id = ? AND syndrome_id = ?',
      [severity, severity, sessionId, syndromeId],
    );
  });

  /// 驳回诊断（置 confirmation_status='rejected'）
  /// 复刻 disputeDiagnosis(sessionId, syndromeId, syndromeName)
  Future<void> disputeDiagnosis(
    String sessionId,
    String syndromeId,
    String syndromeName,
  ) => guardRepoWrite('diagnosis', 'disputeDiagnosis', () async {
    await (_db.update(_db.activeProblems)..where(
          (t) =>
              t.sessionId.equals(sessionId) & t.syndromeId.equals(syndromeId),
        ))
        .write(
          ActiveProblemsCompanion(
            syndromeName: Value(syndromeName),
            confirmationStatus: const Value('rejected'),
            updatedAt: Value(nowSec()),
          ),
        );
  });

  /// 获取单个活跃问题的 DB 行（含 teaching_state）
  /// v19 教学状态机：优先读持久化状态，fallback 到推断
  Future<ActiveProblem?> getActiveProblem(
    String sessionId,
    String syndromeId,
  ) async {
    final rows =
        await (_db.select(_db.activeProblems)..where(
              (t) =>
                  t.sessionId.equals(sessionId) &
                  t.syndromeId.equals(syndromeId) &
                  t.status.equals('active') &
                  t.removedAt.isNull(),
            ))
            .get();
    if (rows.isEmpty) return null;
    return rows.first;
  }

  /// 更新单个症候的教学状态（v19 FSM 持久化）
  /// 写入 teaching_state，与 TeachingState.value 字符串格式对齐
  Future<void> updateTeachingState(
    String sessionId,
    String syndromeId,
    String teachingStateValue,
  ) => guardRepoWrite('diagnosis', 'updateTeachingState', () async {
    await _db.transaction(() async {
      await (_db.update(_db.activeProblems)..where(
            (t) =>
                t.sessionId.equals(sessionId) & t.syndromeId.equals(syndromeId),
          ))
          .write(
            ActiveProblemsCompanion(
              teachingState: Value(teachingStateValue),
              updatedAt: Value(nowSec()),
            ),
          );
    });
  });

  // ════════════ 内部辅助 ════════════

  /// 更新 sessions.diagnosis_summary（重算 total/resolved + top_syndromes）
  /// 复刻原项目 commitDiagnosis 内的 summary 更新逻辑
  Future<void> _updateDiagnosisSummary(String sessionId) =>
      guardRepoWrite('diagnosis', '_updateDiagnosisSummary', () async {
        final problems =
            await (_db.select(_db.activeProblems)..where(
                  (t) => t.sessionId.equals(sessionId) & t.removedAt.isNull(),
                ))
                .get();

        final total = problems.length;
        final resolved = problems.where((p) => p.status == 'resolved').length;
        final active = problems.where((p) => p.status == 'active').toList();
        final topSyndromes = _buildTopSyndromes(active);

        // 获取最新诊断的时间戳
        final latestDiag = await getLatestDiagnosis(sessionId);
        final latestDiagnosedAt = latestDiag?.timestamp ?? 0;

        // 获取当前教学阶段
        final state = await (_db.select(
          _db.teachingState,
        )..where((t) => t.sessionId.equals(sessionId))).getSingleOrNull();
        final currentPhase = state?.currentPhase ?? 'P0_ENGAGE';
        final beginnerLevel = state?.beginnerLevel;

        final summary = {
          'latest_diagnosed_at': latestDiagnosedAt,
          'current_phase': currentPhase,
          'total_problems': total,
          'resolved_problems': resolved,
          'top_syndromes': topSyndromes,
          'beginner_level': ?beginnerLevel,
        };

        await (_db.update(
          _db.sessions,
        )..where((t) => t.id.equals(sessionId))).write(
          SessionsCompanion(
            diagnosisSummary: Value(jsonEncode(summary)),
            updatedAt: Value(nowSec()),
          ),
        );
      });

  /// 按 L3>L2>L1 排序 active 取前 3，转 JSON-friendly map。
  /// 抽离自 _updateDiagnosisSummary（ADR-C73 §4：原 51 行超 R-019 硬上限）。
  List<Map<String, dynamic>> _buildTopSyndromes(List<ActiveProblem> active) {
    active.sort((a, b) {
      const order = {'L3': 0, 'L2': 1, 'L1': 2};
      return (order[a.severity] ?? 3).compareTo(order[b.severity] ?? 3);
    });
    return active.take(3).map((p) {
      return {
        'syndrome_id': p.syndromeId,
        // D-W1：不信用库内 syndrome_name（v46 只归一 id 未动 name，
        // 存量行 id/name 可能错配），统一由注册表按 id 反查。
        'name': syndromeNameOf(p.syndromeId) ?? p.syndromeName,
        'severity': p.severity,
      };
    }).toList();
  }

  /// 跨会话聚合 active_problem 行的公共收口：group by syndrome_id 取最新
  /// （[rows] 须已按 created_at DESC），转视图并按 severity DESC（L3>L2>L1）排序。
  ///
  /// 批次 A：由 [listAllActiveProblems] 抽出，与书籍级版本
  /// [listActiveProblemsForManuscript] 共用（R-019：原方法拆分）。
  List<ActiveProblemView> _groupActiveProblems(List<ActiveProblem> rows) {
    final grouped = <String, ActiveProblem>{};
    for (final r in rows) {
      // 先到者即最新（rows 已按 created_at DESC）
      grouped.putIfAbsent(r.syndromeId, () => r);
    }
    const order = {'L3': 0, 'L2': 1, 'L1': 2};
    return grouped.values.map(_toActiveProblemView).toList()..sort(
      (a, b) => (order[a.severity] ?? 3).compareTo(order[b.severity] ?? 3),
    );
  }

  /// active_problem 行 → 视图（批次 A：抽出以消除重复映射）。
  /// D-W1：syndromeName 统一由注册表按 id 反查，不信用库内字段
  /// （v46 只归一 id 未动 name，存量行 id/name 可能错配）。
  ActiveProblemView _toActiveProblemView(ActiveProblem r) => ActiveProblemView(
    syndromeId: r.syndromeId,
    syndromeName: syndromeNameOf(r.syndromeId) ?? r.syndromeName,
    severity: r.severity,
    confirmationStatus: r.confirmationStatus,
    teachingState: r.teachingState,
    evidenceConfidence: r.evidenceConfidence,
    confirmedAt: r.confirmedAt,
    formFactCount: r.formFactCount,
    formStructure: r.formStructure,
  );

  /// C126 §2.3：新 confirmed 行落库后，裁决同 session 旧 pending 行的终态。
  ///
  /// pending 行症候 id 集合 ⊆ 新 confirmed 行症候 id 集合 → 被正式诊断验证，升级
  /// 'confirmed'；否则 → 被后续正式诊断覆盖，置 'replaced'（保留历史，不删）。
  /// 仅在非教学轮（新写 confirmed 行）路径调用。
  Future<void> _resolvePendingLifecycle(
    String sessionId,
    List<Map<String, dynamic>> confirmedSyndromes,
  ) async {
    final confirmedIds = confirmedSyndromes
        .map((s) => s['syndrome_id'] as String?)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();

    final pendingRows =
        await (_db.select(_db.diagnosisResults)..where(
              (t) => t.sessionId.equals(sessionId) & t.status.equals('pending'),
            ))
            .get();

    for (final row in pendingRows) {
      final pendingIds = _parseSyndromes(row.syndromes)
          .map((s) => s['syndrome_id'] as String?)
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      final upgraded = pendingIds.every(confirmedIds.contains);
      await (_db.update(
        _db.diagnosisResults,
      )..where((t) => t.id.equals(row.id))).write(
        DiagnosisResultsCompanion(
          status: Value(upgraded ? 'confirmed' : 'replaced'),
        ),
      );
    }
  }

  /// 安全解析 syndromes JSON
  /// 复刻 safeParseSyndromes
  List<Map<String, dynamic>> _parseSyndromes(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<Map<String, dynamic>>().toList();
      }
    } catch (e, st) {
      logDecodeFailure(field: 'diagnosis.syndromes', error: e, stack: st);
    }
    return [];
  }

  /// ★ ADR-0012（v50）：把 diagnosis_results.excluded_json（JSON 文本）解码回
  /// [ParsedExclusion] 列表。循 [_parseSyndromes] 先例（边界层 try/catch +
  /// logDecodeFailure 留痕，R-028）：
  ///   - null / 空串 ⇒ const []（存量行恒 NULL，读回空不崩）；
  ///   - 畸形 JSON ⇒ 留痕后退化为 const []（静默降级必留痕）。
  List<ParsedExclusion> _parseExcludedList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(ParsedExclusion.fromJson)
            .toList();
      }
    } catch (e, st) {
      logDecodeFailure(field: 'diagnosis.excluded_json', error: e, stack: st);
    }
    return const [];
  }

  /// ★ ADR-0012（v50）：一行级读取入口——L3 呈现层（T-20261030-02 折叠）
  /// 对历史 DiagnosisRow 取轮次级排除记录的唯一入口。纯函数、零新查询。
  List<ParsedExclusion> excludedOf(DiagnosisRow row) =>
      _parseExcludedList(row.excludedJson);
}
