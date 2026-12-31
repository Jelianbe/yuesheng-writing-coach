// ─────────────────────────────────────────────────────────────
// syndrome_tracker — 症候跨轮次追踪（缺口清单 E 类，SyndromeDetailModal 数据源）
// 真源：yuesheng-android/src/services/syndrome-tracker.service.ts
//
// 从诊断历史（listDiagnosisHistory）聚合每个症候：
//   - occurrenceCount 出现次数 / firstSeen / lastSeen / currentSeverity
//   - recentPoints 最近 5 次诊断（severity + timestamp）
//   - trend 趋势（improving/stable/worsening）：前后半段平均严重度差分
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import '../config/teaching_labels.dart' show severityLabel;
import '../data/repositories/diagnosis_repository.dart';
import '../data/database/database.dart';
import 'decode_guard.dart';

/// 单次诊断记录点（复刻 RN SyndromeTrendPoint）
class SyndromeTrendPoint {
  final int timestamp;
  final String severity; // L1 | L2 | L3
  final String diagnosisId;
  const SyndromeTrendPoint({
    required this.timestamp,
    required this.severity,
    required this.diagnosisId,
  });
}

/// 症候追踪聚合（复刻 RN SyndromeTracked）
class SyndromeTracked {
  final String syndromeId;
  final String name;
  final String currentSeverity;
  final int firstSeen;
  final int lastSeen;
  final int occurrenceCount;
  final String trend; // 'improving' | 'stable' | 'worsening'
  final List<SyndromeTrendPoint> recentPoints;

  const SyndromeTracked({
    required this.syndromeId,
    required this.name,
    required this.currentSeverity,
    required this.firstSeen,
    required this.lastSeen,
    required this.occurrenceCount,
    required this.trend,
    required this.recentPoints,
  });
}

const Map<String, int> _severityScore = {'L1': 1, 'L2': 2, 'L3': 3};

const Map<String, String> _trendLabel = {
  'improving': '好转',
  'stable': '稳定',
  'worsening': '加重',
};

const Map<String, String> _trendColor = {
  'improving': 'success', // 由 UI 层映射到主题色
  'stable': 'neutral',
  'worsening': 'danger',
};

/// 趋势文案（对齐 RN getTrendLabel）
String getTrendLabel(String trend) => _trendLabel[trend] ?? '稳定';

/// 趋势语义（对齐 RN getTrendColor，UI 层据此映射主题色）
String getTrendColor(String trend) => _trendColor[trend] ?? 'neutral';

/// 症候历史追踪注入文本（B 档：让诊断 AI 引用跨轮次出现次数/趋势）。
///
/// 无历史时返回空串（调用方据此跳过注入）。输出为 Markdown 段，
/// 与 buildStructuredSyndromeContext 风格一致；仅陈述聚合事实，
/// 不添加任何「应当如何反馈」的指令——引用与否由模型自主决定。
String formatSyndromeHistory(List<SyndromeTracked> tracked) {
  if (tracked.isEmpty) return '';
  final lines = <String>[];
  lines.add('### 症候历史追踪（跨轮次）');
  lines.add('以下为该学员近期诊断中相关症候的出现历史，供你在本次诊断时如实引用：');
  for (final t in tracked) {
    final sevSeq = t.recentPoints
        .map((p) => _severityWithLabel(p.severity))
        .join(' → ');
    final tail = sevSeq.isEmpty ? '' : '，最近严重度 $sevSeq';
    lines.add(
      '- ${t.syndromeId} ${t.name}：出现 ${t.occurrenceCount} 次，'
      '当前 ${_severityWithLabel(t.currentSeverity)}，趋势 ${getTrendLabel(t.trend)}$tail',
    );
  }
  lines.add('可引用形式：「这个问题已经是第 N 次出现」「比上次轻了一些 / 重了一些」——仅当历史确实支持时使用。');
  lines.add(
    '以上编号与 L 档位只供你填结构化字段；写给学员的正文不得出现编号、L1/L2/L3，也不用「症候」一词，改用问题名或「这个问题」，等级说轻微/中等/严重。',
  );
  return lines.join('\n');
}

/// 档位 + 中文标签（`L2（中等）`）：档位留给结构化字段，中文标签指明学员口径
/// （R-027 甲案：降低模型直接把 `L2` 抄进评语的诱因）。空串原样返回。
String _severityWithLabel(String severity) {
  if (severity.isEmpty) return '';
  return '$severity（${severityLabel(severity)}）';
}

class SyndromeTracker {
  final DiagnosisRepository _repo;
  SyndromeTracker(this._repo);

  /// 聚合会话内所有症候的跨轮次追踪（对齐 RN loadSyndromeTrends）
  Future<List<SyndromeTracked>> loadSyndromeTrends(String sessionId) async {
    // 跨轮次趋势要历史（含 replaced 旧行）：occurrenceCount / trend 靠多轮。
    final rows = await _repo.listAllDiagnosisHistory(sessionId);
    if (rows.isEmpty) return [];

    final map = _aggregateSyndromeMap(rows);
    final result = _finalizeTrends(map);

    // 排序：当前严重度降序 → 出现次数降序（对齐 RN）
    result.sort((a, b) {
      final sevDiff =
          (_severityScore[b.currentSeverity] ?? 0) -
          (_severityScore[a.currentSeverity] ?? 0);
      if (sevDiff != 0) return sevDiff;
      return b.occurrenceCount - a.occurrenceCount;
    });
    return result;
  }

  /// 聚合诊断历史为症候映射（R-019 拆出：loadSyndromeTrends 逐条累加）。
  Map<String, SyndromeTracked> _aggregateSyndromeMap(List<DiagnosisRow> rows) {
    final map = <String, SyndromeTracked>{};
    // 诊断历史按 timestamp DESC；聚合时不依赖行序，逐条累加
    for (final row in rows) {
      final syndromes = _parseSyndromes(row.syndromes);
      for (final s in syndromes) {
        final id = s['syndrome_id'] as String? ?? '';
        if (id.isEmpty) continue;
        final point = SyndromeTrendPoint(
          timestamp: row.timestamp,
          severity: s['severity'] as String? ?? 'L2',
          diagnosisId: row.id,
        );
        final existing = map[id];
        if (existing == null) {
          map[id] = SyndromeTracked(
            syndromeId: id,
            name: s['name'] as String? ?? '',
            currentSeverity: point.severity,
            firstSeen: row.timestamp,
            lastSeen: row.timestamp,
            occurrenceCount: 1,
            trend: 'stable',
            recentPoints: [point],
          );
        } else {
          map[id] = SyndromeTracked(
            syndromeId: existing.syndromeId,
            name: existing.name,
            currentSeverity: row.timestamp > existing.lastSeen
                ? point.severity
                : existing.currentSeverity,
            firstSeen: row.timestamp < existing.firstSeen
                ? row.timestamp
                : existing.firstSeen,
            lastSeen: row.timestamp > existing.lastSeen
                ? row.timestamp
                : existing.lastSeen,
            occurrenceCount: existing.occurrenceCount + 1,
            trend: existing.trend,
            recentPoints: [...existing.recentPoints, point],
          );
        }
      }
    }
    return map;
  }

  /// 聚合结果后处理：排序 recent 窗口 + 计算趋势（R-019 拆出）。
  List<SyndromeTracked> _finalizeTrends(Map<String, SyndromeTracked> map) {
    final result = <SyndromeTracked>[];
    for (final t in map.values) {
      final points = [...t.recentPoints]
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      final recent = points.length > 5
          ? points.sublist(points.length - 5)
          : points;
      result.add(
        SyndromeTracked(
          syndromeId: t.syndromeId,
          name: t.name,
          currentSeverity: t.currentSeverity,
          firstSeen: t.firstSeen,
          lastSeen: t.lastSeen,
          occurrenceCount: t.occurrenceCount,
          trend: computeTrend(recent),
          recentPoints: recent,
        ),
      );
    }
    return result;
  }

  /// 趋势计算：前后半段平均严重度差分（对齐 RN computeTrend）
  String computeTrend(List<SyndromeTrendPoint> points) {
    if (points.length < 2) return 'stable';
    final firstHalf = points.sublist(0, (points.length / 2).ceil());
    final secondHalf = points.sublist((points.length / 2).floor());
    final diff = _avgSeverity(secondHalf) - _avgSeverity(firstHalf);
    if (diff <= -0.3) return 'improving';
    if (diff >= 0.3) return 'worsening';
    return 'stable';
  }

  double _avgSeverity(List<SyndromeTrendPoint> points) {
    if (points.isEmpty) return 0;
    final sum = points.fold<int>(
      0,
      (acc, p) => acc + (_severityScore[p.severity] ?? 0),
    );
    return sum / points.length;
  }

  /// 解析 syndromes JSON（对齐诊断存储格式：List<{syndrome_id, name, severity, ...}>）
  List<Map<String, dynamic>> _parseSyndromes(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is! List) return const [];
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (e, st) {
      logDecodeFailure(field: 'syndromes', error: e, stack: st);
      return const [];
    }
  }
}
