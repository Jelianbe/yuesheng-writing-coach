// ─────────────────────────────────────────────────────────────
// observation_tier —— 批 1 三档归类（呈现语义，不是判决）
//
// 纯函数、无 UI / 仓储依赖。归类只决定摘要卡计数与详情面板分组顺序，
// 不替作者定性、不出总分（设计稿 §4.3 / §4.5）。
// ─────────────────────────────────────────────────────────────

import '../types/editor_observation_types.dart';

/// 观察三档：需要留意 / 值得保留 / 风格特征。
enum ObservationTier { watch, keep, style }

/// 判定顺序：watch → keep → style。
///
/// 冲突例（aligned + pronounced + 出现在 strengths 里）进 watch：
/// pronounced 是「显著」信号，藏进「值得保留」等于替作者说「没问题」
/// （设计稿 §4.3 冲突裁决）。
///
/// 2026-12-10（T-20261207-13 乙案）：keep 命中除 `dimension`（英文 ID）外，
/// **也接受 `dimensionName`（中文维度名）**。理由是「域不一致」——协议要求
/// `strengths` 只填维度 ID，但旧数据与模型偶发会写中文名，只认一种写法时
/// keep 档结构性不可达（真机读数「风格特征恒 1」）。宽容匹配不改判据语义与
/// 顺序（watch > keep > style 不变），也不放宽「显著问题不得藏进值得保留」。
ObservationTier classifyObservationTier(
  EditorObservation observation,
  List<String> strengths,
) {
  if (observation.intentAlignment == 'against' ||
      observation.observationVisibility == 'pronounced') {
    return ObservationTier.watch;
  }
  if (observation.intentAlignment == 'aligned' &&
      _strengthsHitDimension(observation, strengths)) {
    return ObservationTier.keep;
  }
  return ObservationTier.style;
}

/// `strengths` 是否命中该观察的维度：英文 ID 或中文维度名任一同域即算命中。
///
/// 空串一律不参战 —— 空串命中会把「字段缺失」伪装成「有长板」（缺失即伪造）。
bool _strengthsHitDimension(
  EditorObservation observation,
  List<String> strengths,
) {
  final dimension = observation.dimension.trim();
  if (dimension.isNotEmpty && strengths.contains(dimension)) return true;
  final name = observation.dimensionName.trim();
  if (name.isNotEmpty && strengths.contains(name)) return true;
  return false;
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
