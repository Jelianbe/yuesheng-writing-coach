// ─────────────────────────────────────────────────────────────
// ErrorCapturePortAdapter — ErrorCapturePort 的 services 侧实现
// （T-20261222-01 批 3 边界端口倒置）
//
// 委托既有单例，不新增留痕逻辑：
//   captureError        → ErrorHandler.instance.captureError
//   recordDecodeFailure → logDecodeFailure（decode_guard 留痕单一真源）
// ─────────────────────────────────────────────────────────────

import '../contracts/error_capture_port.dart';
import 'decode_guard.dart';
import 'error_handler.dart';

/// [ErrorCapturePort] 适配器：装配点在组合根经 service_ports_registry 绑定。
class ErrorCapturePortAdapter implements ErrorCapturePort {
  const ErrorCapturePortAdapter();

  @override
  void captureError({
    required String level,
    required String category,
    required String message,
    String? stack,
    Map<String, dynamic>? context,
  }) {
    ErrorHandler.instance.captureError(
      level: level,
      category: category,
      message: message,
      stack: stack,
      context: context,
    );
  }

  @override
  void recordDecodeFailure({
    required String field,
    required Object error,
    StackTrace? stack,
    String category = 'database',
  }) {
    logDecodeFailure(
      field: field,
      error: error,
      stack: stack,
      category: category,
    );
  }
}
