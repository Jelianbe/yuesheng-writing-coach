// ─────────────────────────────────────────────────────────────
// InteractionEventPort — 云端埋点端口（边界端口倒置，T-20261222-01 批 3）
//
// 背景：data 层仓储原本直接 import services/interaction_event_service.dart
// （反向依赖，基线存量 #22/#24）。按 ADR-0026 依赖倒置：data 侧只依赖本契约，
// 实现留 services 侧适配器（InteractionEventPortAdapter，委托既有
// InteractionEventService 静态方法），装配点经 service_ports_registry 绑定。
// ─────────────────────────────────────────────────────────────

/// 交互事件埋点端口。
///
/// 形状与既有 `InteractionEventService.record` 逐字对齐。
abstract interface class InteractionEventPort {
  /// 记录一条交互事件（原 `InteractionEventService.record` 调用形状）。
  void record({
    required String eventType,
    required Map<String, Object?> payload,
    required String sessionTag,
  });
}
