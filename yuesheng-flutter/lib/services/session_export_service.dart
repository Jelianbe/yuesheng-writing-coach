// ─────────────────────────────────────────────────────────────
// session_export_service — 会话记录导出（v1.1，可外发反馈通道，JSON）
//
// v1.1 口径（2026-12-27）：
//   · 多选会话：单会话 / 多会话同一结构，统一落 `sessions: [ ... ]`；
//   · diagnoses 全字段原样透传（含裁决态 / 归因键 / 原始 id 等）；
//   · rangeRuns（范围诊断 run + 累加视图）、crossChapter（跨章台账）、
//     errors（该会话相关错误日志，走既有脱敏口径）、llmStats（调用埋点）；
//   · 可选「剔除作品原文」开关：消息正文 / 练习内容 / 诊断引文换成占位；
//   · 脱敏：导出里绝不出现 key / token / 代理地址（沿用 error_handler 口径）。
//
// 分层：
//   1. 纯函数 buildSessionsExportJson —— 组装 JSON，可单测，不含 IO（本文件）；
//   2. IO 编排 collectSessionExport / collectLatestSessionExport —— 见 session_export_io.dart；
//   3. shareSessionExport —— 内存态交给 share_plus。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import '../data/database/database.dart';
import 'decode_guard.dart';

/// 单会话导出数据（IO 层收集好，交给纯函数组装）。
class SessionExportBundle {
  final SessionRow session;
  final List<Message> messages;
  final List<DiagnosisRow> diagnoses;
  final List<TrainingResultRow> trainingResults;
  final List<CharacterFact> characterFacts;
  final List<Map<String, dynamic>> rangeRuns;
  final List<Map<String, dynamic>> crossChapter;
  final List<Map<String, dynamic>> errors;
  final Map<String, dynamic> llmStats;

  const SessionExportBundle({
    required this.session,
    required this.messages,
    required this.diagnoses,
    required this.trainingResults,
    required this.characterFacts,
    required this.rangeRuns,
    required this.crossChapter,
    required this.errors,
    required this.llmStats,
  });
}

/// 导出结果（JSON 内容 + 分享面板展示所需的元信息）
class SessionExportResult {
  final String json;
  final String fileName;
  final int sessionCount;
  final int messageCount;
  final int diagnosisCount;

  const SessionExportResult({
    required this.json,
    required this.fileName,
    required this.sessionCount,
    required this.messageCount,
    required this.diagnosisCount,
  });
}

/// 安全解码 JSON 字符串为 List（非法时留痕并返回空列表）
List<dynamic> _safeJsonList(String? raw, String field) {
  if (raw == null || raw.isEmpty) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) return decoded;
  } catch (e, st) {
    logDecodeFailure(field: 'session_export.$field', error: e, stack: st);
  }
  return [];
}

/// 安全解码 JSON 字符串为 Map（非法时留痕并返回空 Map）
Map<String, dynamic> _safeJsonMap(String? raw, String field) {
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
  } catch (e, st) {
    logDecodeFailure(field: 'session_export.$field', error: e, stack: st);
  }
  return {};
}

/// 「已剔除·N 字」占位。
String _redactPlaceholder(int length) => '[已剔除·$length 字]';

Map<String, dynamic> _messageToJson(Message m, bool redactContent) {
  final content = redactContent
      ? _redactPlaceholder(m.content.length)
      : m.content;
  return {
    'id': m.id,
    'role': m.role,
    'content': content,
    'timestamp': m.timestamp,
    'messageType': m.messageType,
    'references': _safeJsonList(m.referencesJson, 'message.references'),
  };
}

/// 诊断引文（syndromes[].evidence）在剔除原文时换成占位；其余字段原样透传。
List<dynamic> _redactedSyndromes(String raw, bool redactContent) {
  final list = _safeJsonList(raw, 'diagnosis.syndromes');
  if (!redactContent) return list;
  return [
    for (final e in list)
      if (e is Map)
        {
          ...e,
          if (e['evidence'] is List)
            'evidence': [
              for (final q in e['evidence'] as List)
                q is String ? _redactPlaceholder(q.length) : q,
            ],
        }
      else
        e,
  ];
}

Map<String, dynamic> _diagnosisToJson(DiagnosisRow d, bool redactContent) {
  return {
    'id': d.id,
    'sessionId': d.sessionId,
    'messageId': d.messageId,
    'timestamp': d.timestamp,
    'createdAt': d.createdAt,
    'syndromes': _redactedSyndromes(d.syndromes, redactContent),
    'suggestedActions': _safeJsonList(
      d.suggestedActions,
      'diagnosis.suggestedActions',
    ),
    'rootCauseAnalysis': d.rootCauseAnalysis,
    'nextFocus': d.nextFocus,
    'feedbackSummary': d.feedbackSummary,
    'confidence': d.confidence,
    'teachingProgress': _safeJsonMap(
      d.teachingProgress,
      'diagnosis.teachingProgress',
    ),
    // 以下字段原样透传，不改写、不解释。
    'targetRefType': d.targetRefType,
    'targetRefId': d.targetRefId,
    'status': d.status,
    'excludedJson': _safeJsonList(d.excludedJson, 'diagnosis.excludedJson'),
    'chapterHash': d.chapterHash,
    'promptVersion': d.promptVersion,
    'ruleVersion': d.ruleVersion,
    'modelId': d.modelId,
    'temperatureTier': d.temperatureTier,
    'rawSyndromeIds': _safeJsonList(
      d.rawSyndromeIds,
      'diagnosis.rawSyndromeIds',
    ),
    'currentTeachingFocusId': d.currentTeachingFocusId,
    'focusReason': d.focusReason,
  };
}

Map<String, dynamic> _trainingToJson(TrainingResultRow t, bool redactContent) {
  final userContent = redactContent
      ? _redactPlaceholder(t.userContent.length)
      : t.userContent;
  return {
    'id': t.id,
    'syndromeId': t.syndromeId,
    'suggestionId': t.suggestionId,
    'taskType': t.taskType,
    'userContent': userContent,
    'result': t.result,
    'score': t.score,
    'feedback': _safeJsonMap(t.feedbackJson, 'training.feedback'),
    'createdAt': t.createdAt,
  };
}

Map<String, dynamic> _characterToJson(CharacterFact c) {
  return {
    'name': c.name,
    'aliases': _safeJsonList(c.aliases, 'character.aliases'),
    'status': c.status,
    'firstSeenChapter': c.firstSeenChapter,
    'assertions': _safeJsonList(c.assertions, 'character.assertions'),
  };
}

Map<String, dynamic> _sessionToJson(SessionRow s) {
  return {
    'id': s.id,
    'title': s.title,
    'manuscriptId': s.manuscriptId,
    'chapterId': s.chapterId,
    'pinned': s.pinned == 1,
    'diagnosisSummary': _safeJsonMap(
      s.diagnosisSummary,
      'session.diagnosisSummary',
    ),
    'createdAt': s.createdAt,
    'updatedAt': s.updatedAt,
  };
}

/// 累加卡行（`rangeRuns[].rows[].evidence`）也是「诊断引文」：剔除原文时同样
/// 换占位。2026-12-28 真机取证发现此处曾漏剔——勾上「剔除作品原文」后消息与
/// `diagnoses[].syndromes[].evidence` 都换成了占位，唯独累加视图的行引文仍带
/// 原文，等于把承诺「引文换成占位」破了口。只在剔除态下改写，其余原样透传。
List<Map<String, dynamic>> _redactedRangeRuns(
  List<Map<String, dynamic>> runs,
  bool redactContent,
) {
  if (!redactContent) return runs;
  return [
    for (final run in runs)
      {
        ...run,
        if (run['rows'] is List)
          'rows': [
            for (final row in run['rows'] as List)
              if (row is Map)
                {
                  ...row,
                  'evidence': switch (row['evidence']) {
                    final String s => _redactPlaceholder(s.length),
                    final other => other,
                  },
                }
              else
                row,
          ],
      },
  ];
}

/// 组装会话导出 JSON（纯函数，可单测）。
///
/// 结构：
/// ```json
/// {
///   "meta": { "exportVersion": "1.1", "kind": "session-export",
///             "exportedAt", "app", "appVersion", "appBuild", "platform",
///             "redactContent" },
///   "sessions": [ { "session", "messages", "diagnoses", "trainingResults",
///                   "characterFacts", "rangeRuns", "crossChapter",
///                   "errors", "llmStats" }, ... ]
/// }
/// ```
String buildSessionsExportJson({
  required List<SessionExportBundle> bundles,
  required String appVersion,
  String? appBuild,
  required String platform,
  bool redactContent = false,
  int? exportedAt,
}) {
  final now = exportedAt ?? DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final export = {
    'meta': {
      'exportVersion': '1.1',
      'kind': 'session-export',
      'exportedAt': now,
      'app': 'yuesheng-writing-coach',
      'appVersion': appVersion,
      'appBuild': appBuild,
      'platform': platform,
      'redactContent': redactContent,
    },
    'sessions': [
      for (final b in bundles)
        {
          'session': _sessionToJson(b.session),
          'messages': b.messages
              .map((m) => _messageToJson(m, redactContent))
              .toList(),
          'diagnoses': b.diagnoses
              .map((d) => _diagnosisToJson(d, redactContent))
              .toList(),
          'trainingResults': b.trainingResults
              .map((t) => _trainingToJson(t, redactContent))
              .toList(),
          'characterFacts': b.characterFacts.map(_characterToJson).toList(),
          'rangeRuns': _redactedRangeRuns(b.rangeRuns, redactContent),
          'crossChapter': b.crossChapter,
          'errors': b.errors,
          'llmStats': b.llmStats,
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(export);
}

/// 生成会话导出文件名（过滤文件系统非法字符）
String sessionExportFileName({String? sessionLabel, int? sessionCount}) {
  final stamp = DateTime.now().toIso8601String().substring(0, 10);
  final multi = (sessionCount ?? 1) > 1 ? '多会话' : '会话记录';
  final label = sessionLabel?.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
  final base = (label == null || label.isEmpty) ? multi : '$multi-$label';
  return '$base-$stamp.json';
}

/// 把导出 JSON 以**内存态**交给系统分享面板（平台通道，失败向上抛）。
/// 实现见 `session_export_io.dart`。
