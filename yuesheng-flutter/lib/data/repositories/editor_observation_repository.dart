// ─────────────────────────────────────────────────────────────
// Editor Observation Repository
// 复刻 yuesheng-android/src/db/dao/editor-observation-dao.ts
//
// 幂等写入：UNIQUE(session_id, message_id) 冲突则更新（见 insertEditorObservation
// 内的原生 SQL，对齐 reference_repository 既有写法）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/database/utils.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/types/editor_observation_types.dart';
import 'package:writingcoach/utils/editor_countable_fact.dart';
import 'repository_write_guard.dart';

/// 新增 Editor Observation 入参
/// 真源：editor-observation-dao.ts insertEditorObservation params
class InsertEditorObservationParams {
  final String sessionId;
  final String messageId;
  final EditorResult editorResult;
  final bool teacherTriggered;
  final int pronouncedCount;
  final int againstCount;
  final String? targetRefType; // 'manuscript' | 'chapter' | null
  final String? targetRefId;

  /// 诊断入口观察（整章通道）标记：为 true 时落库给每条 observation 记
  /// `reject_reason`（`no_countable_fact` 表示现象句未带可数事实）。
  /// 轻观察通道（实时）为 false，避免把剧情层判据打到表达层通道上。
  final bool markNoCountableFact;

  const InsertEditorObservationParams({
    required this.sessionId,
    required this.messageId,
    required this.editorResult,
    required this.teacherTriggered,
    required this.pronouncedCount,
    required this.againstCount,
    this.targetRefType,
    this.targetRefId,
    this.markNoCountableFact = false,
  });
}

class EditorObservationRepository {
  final AppDatabase _db;
  final AppStateRepository _appStateRepo;

  EditorObservationRepository(this._db)
    : _appStateRepo = AppStateRepository(_db);

  /// 新增/更新编辑观察（幂等：UNIQUE(session_id, message_id) 冲突则更新）
  ///
  /// 真源：editor-observation-dao.ts insertEditorObservation
  /// 说明：drift 的 insertOnConflictUpdate 默认以主键冲突为目标，而本表主键为随机
  /// uuid，无法吸收 (session_id, message_id) 的 UNIQUE 冲突，重复写入会抛 UNIQUE
  /// 异常被静默吞（B17）。故用原生 SQL 指定 UNIQUE 约束（对齐 reference_repository
  /// 既有写法），冲突时更新而非抛错。
  Future<String> insertEditorObservation(
    InsertEditorObservationParams params,
  ) =>
      guardRepoWrite('editor_observation', 'insertEditorObservation', () async {
        final id = generateUuid();
        final now = nowSec();

        await _db.transaction(() async {
          await _db.customStatement(
            '''
            INSERT INTO editor_observation (
              id, session_id, message_id, possible_intent, intent_confidence,
              observations, overall_impression, strengths, teacher_triggered,
              pronounced_count, against_count, target_ref_type, target_ref_id,
              timestamp, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(session_id, message_id) DO UPDATE SET
              possible_intent = excluded.possible_intent,
              intent_confidence = excluded.intent_confidence,
              observations = excluded.observations,
              overall_impression = excluded.overall_impression,
              strengths = excluded.strengths,
              teacher_triggered = excluded.teacher_triggered,
              pronounced_count = excluded.pronounced_count,
              against_count = excluded.against_count,
              target_ref_type = excluded.target_ref_type,
              target_ref_id = excluded.target_ref_id,
              timestamp = excluded.timestamp
            ''',
            [
              id,
              params.sessionId,
              params.messageId,
              params.editorResult.possibleIntent,
              params.editorResult.intentConfidence,
              jsonEncode(
                _serializeObservations(
                  params.editorResult.observations,
                  markNoCountableFact: params.markNoCountableFact,
                ),
              ),
              params.editorResult.overallImpression,
              jsonEncode(params.editorResult.strengths),
              params.teacherTriggered ? 1 : 0,
              params.pronouncedCount,
              params.againstCount,
              params.targetRefType,
              params.targetRefId,
              now,
              now,
            ],
          );
        });

        return id;
      });

  /// 获取 session 最近 N 条 observation（默认 20）
  Future<List<EditorObservationRow>> getRecentObservations(
    String sessionId, {
    int limit = 20,
  }) async {
    return (_db.select(_db.editorObservations)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ])
          ..limit(limit))
        .get();
  }

  /// 取本轮时间窗内（`timestamp >= sinceUnixSec`）最近 N 条 observation。
  ///
  /// 对齐口径：与本卡「本轮诊断」绑定，排除上一轮及更早的陈旧观察；
  /// `sinceUnixSec` 由装配侧按上一条诊断落库时间给出（无上一条 ⇒ 0）。
  Future<List<EditorObservationRow>> getObservationsSince(
    String sessionId,
    int sinceUnixSec, {
    int limit = 1,
  }) async {
    return (_db.select(_db.editorObservations)
          ..where(
            (t) =>
                t.sessionId.equals(sessionId) &
                t.timestamp.isBiggerOrEqualValue(sinceUnixSec),
          )
          ..orderBy([
            (t) =>
                OrderingTerm(expression: t.timestamp, mode: OrderingMode.desc),
          ])
          ..limit(limit))
        .get();
  }

  /// 统计 session 的 observation 总数
  /// 真源：editor-observation-dao.ts countObservations
  Future<int> countObservations(String sessionId) async {
    final query = _db.selectOnly(_db.editorObservations)
      ..addColumns([_db.editorObservations.id.count()])
      ..where(_db.editorObservations.sessionId.equals(sessionId));
    final row = await query.getSingle();
    return row.read(_db.editorObservations.id.count()) ?? 0;
  }

  /// 统计 session 中教师触发的 observation 数（teacher_triggered=1）。
  ///
  /// 单通道登记（T-20261207-16，U1 裁定②撤除）：当前**无生产来源**——教师
  /// 触发通道未接线，生产端两处写入点均硬写 `teacherTriggered: false`：
  /// `diagnosis_entry_observation_service.dart:122`、
  /// `realtime_observation_service.dart:189`（入口自动观察不计入教师触发）。
  /// 函数保留供历史读数与将来重接线；审计卡展示口径已摘除本统计。
  /// 真源：editor-observation-dao.ts countTriggeredObservations
  Future<int> countTriggeredObservations(String sessionId) async {
    final query = _db.selectOnly(_db.editorObservations)
      ..addColumns([_db.editorObservations.id.count()])
      ..where(
        _db.editorObservations.sessionId.equals(sessionId) &
            _db.editorObservations.teacherTriggered.equals(1),
      );
    final row = await query.getSingle();
    return row.read(_db.editorObservations.id.count()) ?? 0;
  }

  /// 获取 session 全部 observation（时间正序，审计用）
  Future<List<EditorObservationRow>> getAllObservations(
    String sessionId,
  ) async {
    return (_db.select(_db.editorObservations)
          ..where((t) => t.sessionId.equals(sessionId))
          ..orderBy([(t) => OrderingTerm(expression: t.timestamp)]))
        .get();
  }

  /// 根据 message_id 获取单条 observation
  Future<EditorObservationRow?> getObservationByMessage(
    String messageId,
  ) async {
    return (_db.select(_db.editorObservations)
          ..where((t) => t.messageId.equals(messageId))
          ..limit(1))
        .getSingleOrNull();
  }

  // ── 本轮观察尝试结果标记（T-20261208-06 · 不改 schema）──
  //
  // 失败时观察行不落库，界面无法区分「真没观察」与「观察没取得」。
  // 不新增表/列：复用既有 app_state KV，每 messageId 一键、覆盖写；
  // 观察成功落库后即删键，不累积。键形如 `obs_attempt:<sessionId>:<messageId>`。

  static String _attemptKey(String sessionId, String messageId) =>
      'obs_attempt:$sessionId:$messageId';

  /// 登记本轮观察尝试结果（失败分型：no_marker / truncated / error）。
  Future<void> recordObservationAttempt(
    String sessionId,
    String messageId,
    String issue,
  ) => guardRepoWrite(
    'editor_observation',
    'recordObservationAttempt',
    () async {
      await _appStateRepo.setValue(_attemptKey(sessionId, messageId), issue);
    },
  );

  /// 读取本轮观察尝试结果；无登记 ⇒ null（未尝试或已成功清键）。
  Future<String?> getObservationAttempt(
    String sessionId,
    String messageId,
  ) async => _appStateRepo.getValue(_attemptKey(sessionId, messageId));

  /// 观察成功落库后清除尝试标记（失败键随下次失败覆盖，不残留）。
  Future<void> clearObservationAttempt(String sessionId, String messageId) =>
      guardRepoWrite('editor_observation', 'clearObservationAttempt', () async {
        final attempt = _attemptKey(sessionId, messageId);
        await (_db.delete(
          _db.appStates,
        )..where((t) => t.key.equals(attempt))).go();
      });
}

List<Map<String, dynamic>> _serializeObservations(
  List<EditorObservation> observations, {
  bool markNoCountableFact = false,
}) {
  return observations
      .map(
        (o) => {
          'dimension': o.dimension,
          'dimension_name': o.dimensionName,
          'phenomenon': o.phenomenon,
          'evidence': o.evidence,
          'reader_impact': o.readerImpact,
          'observation_visibility': o.observationVisibility,
          'intent_alignment': o.intentAlignment,
          // 诊断入口通道专属（T-20261210-08）：无计数记原因，供审计面读数；
          // 轻观察通道不写该键（不把剧情层判据打到表达层通道）。
          if (markNoCountableFact && !hasCountableFact(o.phenomenon))
            'reject_reason': 'no_countable_fact',
        },
      )
      .toList();
}

/// 反序列化：observations JSON 串 → 观察列表（[_serializeObservations] 的逆）。
///
/// 宽容解析：整体解析失败返 null（不抛）；单条字段缺失按空串 / 空列表兜底，
/// 不丢整条。键名与落库口径逐字一致（snake_case）。
List<EditorObservation>? deserializeObservations(String rawJson) {
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) return null;
    return [
      for (final e in decoded)
        if (e is Map)
          EditorObservation(
            dimension: e['dimension'] is String ? e['dimension'] as String : '',
            dimensionName: e['dimension_name'] is String
                ? e['dimension_name'] as String
                : '',
            phenomenon: e['phenomenon'] is String
                ? e['phenomenon'] as String
                : '',
            evidence:
                (e['evidence'] as List?)?.map((x) => x.toString()).toList() ??
                const [],
            readerImpact: e['reader_impact'] is String
                ? e['reader_impact'] as String
                : '',
            observationVisibility: e['observation_visibility'] is String
                ? e['observation_visibility'] as String
                : '',
            intentAlignment: e['intent_alignment'] is String
                ? e['intent_alignment'] as String
                : '',
          ),
    ];
  } catch (_) {
    return null;
  }
}

/// 反序列化：strengths JSON 串 → 维度 id 列表；解析失败返 null（不抛）。
List<String>? deserializeStrengths(String rawJson) {
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) return null;
    return decoded.whereType<String>().where((s) => s.isNotEmpty).toList();
  } catch (_) {
    return null;
  }
}
