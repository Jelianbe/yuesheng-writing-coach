// ─────────────────────────────────────────────────────────────
// InteractionEventPortAdapter — InteractionEventPort 的 services 侧实现
// （T-20261222-01 批 3 边界端口倒置）
//
// 委托既有静态方法 InteractionEventService.record，不新增埋点逻辑。
// ─────────────────────────────────────────────────────────────

import '../contracts/interaction_event_port.dart';
import 'interaction_event_service.dart';

/// [InteractionEventPort] 适配器：装配点在组合根经 service_ports_registry 绑定。
class InteractionEventPortAdapter implements InteractionEventPort {
  const InteractionEventPortAdapter();

  @override
  void record({
    required String eventType,
    required Map<String, Object?> payload,
    required String sessionTag,
  }) {
    InteractionEventService.record(
      eventType: eventType,
      payload: payload,
      sessionTag: sessionTag,
    );
  }
}
