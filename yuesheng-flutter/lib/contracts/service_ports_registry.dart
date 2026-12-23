// ─────────────────────────────────────────────────────────────
// service_ports_registry — 跨层端口装配注册表（DIP，T-20261222-01 批 3）
//
// 倒置形状：
//   data / providers / widgets 侧只依赖 contracts 端口；
//   services 侧适配器在组合根（providers/app_providers.dart）启动期绑定；
//   仓储构造时未显式传端口 ⇒ 取本注册表当前绑定。
//
// 未绑定兜底：未绑定时端口落到 contracts 内的空实现（留痕 / 埋点 / 失效被丢弃）。
// 生产路径组合根必绑；空实现仅覆盖测试或启动早期边缘状态——既有行为在
// 绑定后由 services 适配器逐字委托，不改变调用载荷、时机与降级语义。
// ─────────────────────────────────────────────────────────────

import 'error_capture_port.dart';
import 'interaction_event_port.dart';
import 'teaching_state_cache_port.dart';

ErrorCapturePort? _errorCapture;
InteractionEventPort? _interactionEvent;
TeachingStateCachePort? _teachingStateCache;

/// 绑定错误 / 解析降级留痕端口（services 适配器在组合根调用一次）。
void bindErrorCapturePort(ErrorCapturePort port) {
  _errorCapture = port;
}

/// 绑定云端埋点端口（services 适配器在组合根调用一次）。
void bindInteractionEventPort(InteractionEventPort port) {
  _interactionEvent = port;
}

/// 绑定教学状态缓存失效端口（services 适配器在组合根调用一次）。
void bindTeachingStateCachePort(TeachingStateCachePort port) {
  _teachingStateCache = port;
}

/// 当前错误留痕端口；未绑定走空实现兜底。
ErrorCapturePort get errorCapturePort =>
    _errorCapture ?? const _NoopErrorCapture();

/// 当前埋点端口；未绑定走空实现兜底。
InteractionEventPort get interactionEventPort =>
    _interactionEvent ?? const _NoopInteractionEvent();

/// 当前缓存失效端口；未绑定走空实现兜底。
TeachingStateCachePort get teachingStateCachePort =>
    _teachingStateCache ?? const _NoopTeachingStateCache();

/// 测试 / 装配重置：清空已绑定端口（测试 tearDown 可用）。
void resetServicePortsForTest() {
  _errorCapture = null;
  _interactionEvent = null;
  _teachingStateCache = null;
}

class _NoopErrorCapture implements ErrorCapturePort {
  const _NoopErrorCapture();

  @override
  void captureError({
    required String level,
    required String category,
    required String message,
    String? stack,
    Map<String, dynamic>? context,
  }) {}

  @override
  void recordDecodeFailure({
    required String field,
    required Object error,
    StackTrace? stack,
    String category = 'database',
  }) {}
}

class _NoopInteractionEvent implements InteractionEventPort {
  const _NoopInteractionEvent();

  @override
  void record({
    required String eventType,
    required Map<String, Object?> payload,
    required String sessionTag,
  }) {}
}

class _NoopTeachingStateCache implements TeachingStateCachePort {
  const _NoopTeachingStateCache();

  @override
  void invalidate(String sessionId) {}
}
