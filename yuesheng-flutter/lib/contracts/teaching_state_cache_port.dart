// ─────────────────────────────────────────────────────────────
// TeachingStateCachePort — 教学状态缓存失效端口（边界端口倒置，T-20261222-01 批 3）
//
// 背景：data 层 diagnosis_repository 原本直接 import
// services/teaching_state_cache.dart（反向依赖，基线存量 #6）。
// 按 ADR-0026 依赖倒置：data 侧只依赖本契约，实现留 services 侧适配器
// （TeachingStateCachePortAdapter，委托既有 invalidateTeachingStates），
// 装配点经 service_ports_registry 绑定。
//
// 读 / 写缓存（readCachedTeachingStates / writeCachedTeachingStates）
// 仍由 widgets 侧直接消费 services，不在本端口射程内。
// ─────────────────────────────────────────────────────────────

/// 教学状态缓存失效端口。
abstract interface class TeachingStateCachePort {
  /// 失效指定会话的教学状态缓存（原 `invalidateTeachingStates` 调用形状）。
  void invalidate(String sessionId);
}
