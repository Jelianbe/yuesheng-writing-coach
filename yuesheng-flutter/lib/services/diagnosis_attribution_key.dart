// ─────────────────────────────────────────────────────────────
// diagnosis_attribution_key — 诊断归因键读数（体检表 G10，2026-12-12）
//
// 缺口：`diagnosis_results.model_id / temperature_tier` 两列自 v52 起恒 NULL，
// `groupDiagnoses` 的 `attributionComplete` 因此恒 false——归组把「不同模型 /
// 不同温度档」的两次测量当成同一次测量。
//
// 本读取器只做读数，不产生副作用、不改请求体：
//   - 模型 id：LlmClient 最近一次实际下发的 `model`（从未调用 ⇒ null）；
//     刻意不回读配置存储——测试环境无插件会挂起，且归因要的是「这次用的谁」
//   - 温度档：app_state `diagnosis_temperature`；**未设归一为默认档 `flexible`**
//     （`diagnosisTemperatureOf(null)` 本就返回首个预设 = 现网 0.7），据此写的是
//     「这次实际生效的档」而不是「用户有没有点过设置」——旧口径把默认档写成 NULL，
//     真机 8 跑 temperature_tier 全 NULL、`attributionComplete` 恒 false，等于归因
//     面永远缺一维。
// 任一读取失败一律返回 null，不阻断诊断落库（与 X-041c 同款降级口径）。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/config/diagnosis_temperature.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/services/llm_client.dart';

/// 归因键读取器（构造注入；handler 只留一跳）。
class DiagnosisAttributionKeyReader {
  const DiagnosisAttributionKeyReader({
    required this.llmClient,
    this.appStateRepo,
  });

  final LlmClient llmClient;

  /// 可选：未装配则温度档为 null（旧测试构造不破）。
  final AppStateRepository? appStateRepo;

  /// 当前生效模型 id；读失败 ⇒ null。
  Future<String?> modelId() async {
    try {
      return llmClient.lastServedModel;
    } catch (_) {
      return null;
    }
  }

  /// 诊断温度档 key（`flexible` / `steady`）。
  ///
  /// 未设 ⇒ `flexible`（默认档 = 现网 0.7，`diagnosisTemperatureOf(null)` 同口径）；
  /// 仓储未装配 / 读失败 ⇒ null（那是「未测」，不是「默认档」）。
  Future<String?> temperatureTier() async {
    final repo = appStateRepo;
    if (repo == null) return null;
    try {
      final stored = await repo.getDiagnosisTemperature();
      return diagnosisTemperatureOf(stored).key;
    } catch (_) {
      return null;
    }
  }
}
