// ─────────────────────────────────────────────────────────────
// observation_tier —— 批 1 三档归类（呈现语义，不是判决）
//
// 纯函数、无 UI / 仓储依赖。归类只决定摘要卡计数与详情面板分组顺序，
// 不替作者定性、不出总分（设计稿 §4.3 / §4.5）。
// ─────────────────────────────────────────────────────────────

import 'editor_validator.dart';

/// 观察三档：需要留意 / 值得保留 / 风格特征。
enum ObservationTier { watch, keep, style }

/// 判定顺序：watch → keep → style。
///
/// 冲突例（aligned + pronounced + 出现在 strengths 里）进 watch：
/// pronounced 是「显著」信号，藏进「值得保留」等于替作者说「没问题」
/// （设计稿 §4.3 冲突裁决）。
ObservationTier classifyObservationTier(
  EditorObservation observation,
  List<String> strengths,
) {
  if (observation.intentAlignment == 'against' ||
      observation.observationVisibility == 'pronounced') {
    return ObservationTier.watch;
  }
  if (observation.intentAlignment == 'aligned' &&
      strengths.contains(observation.dimension)) {
    return ObservationTier.keep;
  }
  return ObservationTier.style;
}

/// 档位 → 落库 / 往返字符串（枚举名，稳定不随文案改）。
String observationTierCode(ObservationTier tier) => tier.name;

/// 字符串 → 档位；非法 / 缺失返 null（宽容解析，不抛）。
ObservationTier? observationTierFromCode(String? code) {
  return switch (code) {
    'watch' => ObservationTier.watch,
    'keep' => ObservationTier.keep,
    'style' => ObservationTier.style,
    _ => null,
  };
}

/// 三档档位名（授权文案常量，逐字不可改；摘要卡与详情面板共用，避免双写漂移）。
const String kTierWatch = '需要留意';
const String kTierKeep = '值得保留';
const String kTierStyle = '风格特征';
