// ─────────────────────────────────────────────────────────────
// runner_progressive_steps — 分块诊断纯步骤（R-019 职责级外提）
//
// 从 WritingCoachDiagnosisRunner 外提的温度档 / 流式增量 / 进度标签辅助。
// 这些步骤只经宿主接口 [WritingCoachPanelHost] 暴露的公开 getter 与显式
// `ref` 取数，不触碰 Runner 私有字段，也不持有验证层装配点；故以显式入参
// 外提，父类保留编排路由与被接线判据钉住的 gate 装配。
//
// 无反向依赖：本库不 import Runner 文件，父文件单向 import 本库，不新增循环环。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/repositories/app_state_repository.dart';
import '../../../providers/app_providers.dart';
import '../../config/diagnosis_temperature.dart';
import 'writing_coach_panel_host.dart';
import 'writing_coach_panel_store.dart' show writingCoachStoreProvider;
import 'diagnosis_progress_label.dart';

/// W-18 用户温度档（merge 段；灵活档 ⇒ null ⇒ 请求体逐字节不变）。
Future<double?> mergeTemperature(WidgetRef ref) async => mergeTemperatureFor(
  await AppStateRepository(
    ref.read(appDatabaseProvider),
  ).getDiagnosisTemperature(),
);

/// 流式增量落 store（分块 merge 段回调）。
void appendStreamingDelta(WidgetRef ref, String chapterId, String delta) => ref
    .read(writingCoachStoreProvider(chapterId).notifier)
    .appendStreamingContent(delta);

/// 进度标签回写（分块进度回调）。
void stageLabel(
  WritingCoachPanelHost host,
  String phase,
  int current,
  int total,
) {
  final l = diagnosisProgressLabel(phase, current, total);
  if (host.isMounted && l != null) host.streamStageLabel = l;
}

/// 诊断行 syndromes JSON → (id, severity) 轻量对（损坏降级空表）。
List<({String id, String severity})> syndromePairsOf(String raw) {
  try {
    final list = raw.isEmpty ? <dynamic>[] : jsonDecode(raw) as List<dynamic>;
    return list
        .map(
          (e) => e is Map<String, dynamic>
              ? (
                  id: e['syndrome_id'] as String? ?? '',
                  severity: e['severity'] as String? ?? '',
                )
              : null,
        )
        .whereType<({String id, String severity})>()
        .where((s) => s.id.isNotEmpty)
        .toList();
  } catch (_) {
    return const [];
  }
}
