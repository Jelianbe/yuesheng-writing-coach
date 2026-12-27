// ─────────────────────────────────────────────────────────────
// session_export_io — 会话导出 v1.1 的 IO 编排层（从 service 拆出，控 R-019 文件级）
//
// 纯函数组装在 `session_export_service.dart`；本文件只负责按会话读库、装配 bundle、
// 读取版本号并交给纯函数组装。脱敏口径复用 error_handler.redactSensitive。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../data/database/database.dart';
import '../data/repositories/character_fact_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/error_log_repository.dart';
import '../data/repositories/session_repository.dart';
import '../data/repositories/training_result_repository.dart';
import 'cross_chapter_ledger_reader.dart';
import 'diagnosis_run.dart';
import 'error_handler.dart';
import 'range_diagnosis_summary.dart';
import 'session_export_service.dart';

export 'session_export_service.dart';

/// 范围诊断 run + 累加视图（复用既有累加读模型，不另算一份）。
Future<Map<String, dynamic>?> _rangeRunOf(
  AppDatabase db,
  String sessionId,
) async {
  final store = DiagnosisRunStore(db);
  final run = await store.load(sessionId);
  if (run == null) return null;
  final summary = await buildRangeDiagnosisSummary(db: db, run: run);
  return {
    'run': {
      'fromNo': run.fromNo,
      'toNo': run.toNo,
      'status': run.status.name,
      'doneCount': run.doneCount,
      'totalChapters': run.totalChapters,
      'updatedAt': run.updatedAt,
    },
    'manuscriptId': run.manuscriptId,
    'diagnosedChapters': summary?.diagnosedChapters,
    'totalChapters': summary?.totalChapters,
    'rows': [
      if (summary != null)
        for (final r in summary.rows)
          {
            'syndromeId': r.syndromeId,
            'name': r.name,
            'severity': r.severity.value,
            'chapterOrders': r.chapterOrders,
            'evidence': r.firstEvidence,
          },
    ],
  };
}

/// 跨章台账：manuscriptId 非空才读；空 / 读失败 ⇒ []（不编造）。
Future<List<Map<String, dynamic>>> _crossChapterOf(
  AppDatabase db,
  String? manuscriptId,
) async {
  final mid = (manuscriptId ?? '').trim();
  if (mid.isEmpty) return const [];
  final ledger = await readCrossChapterLedger(db: db, manuscriptId: mid);
  if (ledger == null) return const [];
  return [ledger.toJson()];
}

/// 一条错误日志导出（message/stack/context 字符串值走既有脱敏口径）。
Map<String, dynamic> _errorEntryToJson(ErrorLogEntry e) {
  Map<String, dynamic>? redactContext(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    return {
      for (final en in raw.entries)
        en.key: en.value is String
            ? ErrorHandler.redactSensitive(en.value as String)
            : en.value,
    };
  }

  return {
    'id': e.id,
    'level': e.level,
    'category': e.category,
    'message': ErrorHandler.redactSensitive(e.message),
    'stack': e.stack == null ? null : ErrorHandler.redactSensitive(e.stack),
    'context': redactContext(e.context),
    'createdAt': e.createdAt,
  };
}

/// 该会话相关错误日志（error_logs 无 sessionId 列，只能按 context.sessionId 匹配；
/// 匹配不到 ⇒ []，不编造会话关联）。最近 50 条。
Future<List<Map<String, dynamic>>> _errorsOf(
  ErrorLogRepository repo,
  String sessionId,
) async {
  final all = await repo.queryErrorLogs(query: ErrorLogQuery(limit: 500));
  final matched = all
      .where((e) => e.context?['sessionId'] == sessionId)
      .take(50)
      .toList();
  return matched.map(_errorEntryToJson).toList();
}

/// 调用埋点统计：来源是 error_logs 里 event='llm_call' 的 api 日志，按会话聚合。
///
/// 口径与既有 `llm_usage_report.dart`（`loadWeekLlmUsage` / `LlmUsageReport`）的
/// 已知差异点（导出侧有意保持，勿让两份各说各话；改动前先对齐）：
///  · 维度：usage_report 全局聚合；本函数按 `context.session_id` 拆分到会话；
///  · 窗口：usage_report 只取本周（weekStartEpochSecCst）；本函数不限窗口、取全历史；
///  · 分类：usage_report 按 category='api' + event 分派 skipped / nonCallApi；本函数
///    仅按 event='llm_call' 匹配，坏字段按 `??0` 累加（分类更粗，不单独计数）；
///  · 读数：`promptTokens` 直读 sink 写入的 `prompt_tokens`，未像 usage_report 那样
///    由 cached + miss 派生。
///
/// 诚实计数：匹配 0 条不补零 —— 「没埋点」与「没跑起来」外观相同，写成 calls:0 等于
/// 把未知说成确定；这种情况返回 unavailable，不输出 calls / token 字段。
Future<Map<String, dynamic>> _llmStatsOf(
  ErrorLogRepository repo,
  String sessionId,
) async {
  try {
    final all = await repo.queryErrorLogs(query: ErrorLogQuery(limit: 500));
    int calls = 0;
    int promptTokens = 0;
    int completionTokens = 0;
    int cachedTokens = 0;
    int missTokens = 0;
    int reasoningTokens = 0;
    for (final e in all) {
      final ctx = e.context;
      if (ctx == null) continue;
      if (ctx['event'] != 'llm_call') continue;
      if (ctx['session_id'] != sessionId) continue;
      calls++;
      promptTokens += (ctx['prompt_tokens'] as num? ?? 0).toInt();
      completionTokens += (ctx['completion_tokens'] as num? ?? 0).toInt();
      cachedTokens += (ctx['cached_tokens'] as num? ?? 0).toInt();
      missTokens += (ctx['miss_tokens'] as num? ?? 0).toInt();
      reasoningTokens += (ctx['reasoning_tokens'] as num? ?? 0).toInt();
    }
    if (calls == 0) {
      return {'unavailable': true, 'reason': '本机未匹配到该会话的 llm_call 埋点'};
    }
    return {
      'source': 'error_logs:llm_call',
      'calls': calls,
      'promptTokens': promptTokens,
      'completionTokens': completionTokens,
      'cachedTokens': cachedTokens,
      'missTokens': missTokens,
      'reasoningTokens': reasoningTokens,
    };
  } catch (e) {
    return {'unavailable': true, 'reason': '调用埋点读取失败：$e'};
  }
}

/// 单个会话装配导出 bundle（消息 / 诊断 / 练习 / 事实 / 范围 run / 跨章 / 错误 / 统计）。
Future<SessionExportBundle> _collectBundle(
  AppDatabase db,
  SessionRow session,
  ErrorLogRepository errorRepo,
) async {
  final sessionRepo = SessionRepository(db);
  final diagnosisRepo = DiagnosisRepository(db);
  final trainingRepo = TrainingResultRepository(db);
  final factRepo = CharacterFactRepository(db);

  final messages = await sessionRepo.listMessages(session.id);
  final diagnoses = await diagnosisRepo.getAllDiagnosisRows(
    sessionId: session.id,
  );
  final trainingResults = await trainingRepo.queryBySession(session.id);
  final characterFacts = session.manuscriptId == null
      ? const <CharacterFact>[]
      : await factRepo.listCharacters(session.manuscriptId!);

  final rangeRun = await _rangeRunOf(db, session.id);
  final rangeRuns = rangeRun == null ? <Map<String, dynamic>>[] : [rangeRun];
  final crossChapter = await _crossChapterOf(db, session.manuscriptId);
  final errors = await _errorsOf(errorRepo, session.id);
  final llmStats = await _llmStatsOf(errorRepo, session.id);

  return SessionExportBundle(
    session: session,
    messages: messages,
    diagnoses: diagnoses,
    trainingResults: trainingResults,
    characterFacts: characterFacts,
    rangeRuns: rangeRuns,
    crossChapter: crossChapter,
    errors: errors,
    llmStats: llmStats,
  );
}

/// 按选中会话收集导出数据（IO 编排）。
///
/// [sessions] 为调用方已按多选 + 时间范围筛好的会话；空列表返回 null。
Future<SessionExportResult?> collectSessionExport(
  AppDatabase db, {
  required List<SessionRow> sessions,
  bool redactContent = false,
  int? exportedAt,
}) async {
  if (sessions.isEmpty) return null;
  final errorRepo = ErrorLogRepository(db);

  final bundles = <SessionExportBundle>[];
  var messageCount = 0;
  var diagnosisCount = 0;
  for (final session in sessions) {
    final bundle = await _collectBundle(db, session, errorRepo);
    messageCount += bundle.messages.length;
    diagnosisCount += bundle.diagnoses.length;
    bundles.add(bundle);
  }

  String appVersion = '';
  String appBuild = '';
  try {
    final info = await PackageInfo.fromPlatform();
    appVersion = info.version;
    appBuild = info.buildNumber;
  } catch (_) {
    // 测试 / 无平台通道环境下读不到版本号：留空，不编造。
  }

  final json = buildSessionsExportJson(
    bundles: bundles,
    appVersion: appVersion,
    appBuild: appBuild,
    platform: defaultTargetPlatform.name,
    redactContent: redactContent,
    exportedAt: exportedAt,
  );

  final label = sessions.length == 1 ? sessions.first.title : null;
  return SessionExportResult(
    json: json,
    fileName: sessionExportFileName(
      sessionLabel: label,
      sessionCount: sessions.length,
    ),
    sessionCount: sessions.length,
    messageCount: messageCount,
    diagnosisCount: diagnosisCount,
  );
}

/// 兼容旧入口：只导最近一个会话（内部走 v1.1 多会话组装）。
Future<SessionExportResult?> collectLatestSessionExport(
  AppDatabase db, {
  int? exportedAt,
}) async {
  final sessions = await SessionRepository(db).listSessions();
  if (sessions.isEmpty) return null;
  return collectSessionExport(
    db,
    sessions: [sessions.first],
    exportedAt: exportedAt,
  );
}

/// 把导出 JSON 以**内存态**交给系统分享面板（平台通道，失败向上抛）。
Future<void> shareSessionExport({
  required String json,
  required String fileName,
  String? subject,
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile.fromData(
          utf8.encode(json),
          name: fileName,
          mimeType: 'application/json',
        ),
      ],
      // share_plus 在非 web 平台会忽略 XFile.name，必须显式传 fileNameOverrides。
      fileNameOverrides: [fileName],
      subject: subject,
    ),
  );
}
