// v52 归组读数的**原始症候 id 序列化**纯函数（T-20261210-02 降层第 1 批）。
//
// 纯函数、零仓储 / 服务依赖（仅 dart:convert）；由 diagnosis_repository 写入
// `raw_syndrome_ids` 列时调用。归组读写主链仍在 `services/diagnosis_run_store.dart`。
import 'dart:convert';

/// 本轮**原始**症候 id 列表（JSON string[]，未经任何消费侧改写）。
///
/// 为什么不能只靠 `syndromes` 列：该列历史上曾按 NO_OP 丢掉「与上一轮同
/// severity 的症候」（2026-12-12 起 confirmed 路径已改为全量写入，但存量行仍是
/// 旧口径）。只看 `syndromes` 算交集，会把旧行里的「稳定复现」算成消失（把真
/// 稳定判成 oneOff）⇒ 原始 id 独立成列，跨口径可比。
String rawSyndromeIdsOf(List<Map<String, dynamic>> syndromes) => jsonEncode([
  for (final s in syndromes)
    if ((s['syndrome_id'] as String?)?.trim().isNotEmpty ?? false)
      s['syndrome_id'],
]);
