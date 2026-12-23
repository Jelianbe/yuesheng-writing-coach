// ─────────────────────────────────────────────────────────────
// TeachingStateCachePortAdapter — TeachingStateCachePort 的 services 侧实现
// （T-20261222-01 批 3 边界端口倒置）
//
// 委托既有 invalidateTeachingStates，不新增缓存失效逻辑。
// ─────────────────────────────────────────────────────────────

import '../contracts/teaching_state_cache_port.dart';
import 'teaching_state_cache.dart';

/// [TeachingStateCachePort] 适配器：装配点在组合根经 service_ports_registry 绑定。
class TeachingStateCachePortAdapter implements TeachingStateCachePort {
  const TeachingStateCachePortAdapter();

  @override
  void invalidate(String sessionId) {
    invalidateTeachingStates(sessionId);
  }
}
