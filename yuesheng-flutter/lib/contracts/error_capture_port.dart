// ─────────────────────────────────────────────────────────────
// ErrorCapturePort — 错误 / 解析降级留痕端口（边界端口倒置，T-20261222-01 批 3）
//
// 背景：data 层仓储原本直接 import services/decode_guard.dart、
// services/error_handler.dart（反向依赖，基线存量 #7/#8/#11/#13/#18/#21/#23）。
// 按 ADR-0026 依赖倒置：data 侧只依赖本契约，实现留 services 侧适配器
// （ErrorCapturePortAdapter，委托既有 ErrorHandler 单例与 decode_guard 留痕），
// 装配点在 providers 组合根经 service_ports_registry 绑定。
//
// D3 合并口径：decode_guard 的解析失败留痕与 error_handler 的通用留痕
// 并入同一端口，不逐条倒置日志边。
// ─────────────────────────────────────────────────────────────

/// 错误 / 警告留痕端口。
///
/// 形状与既有 `ErrorHandler.captureError` 逐字对齐；`recordDecodeFailure`
/// 形状与既有 `logDecodeFailure` 逐字对齐（field / error / stack / category）。
abstract interface class ErrorCapturePort {
  /// 落一条错误 / 警告日志（原 `ErrorHandler.instance.captureError` 调用形状）。
  void captureError({
    required String level,
    required String category,
    required String message,
    String? stack,
    Map<String, dynamic>? context,
  });

  /// 记录一次数据解析失败降级（原 `logDecodeFailure` 调用形状，R-028 静默降级必留痕）。
  void recordDecodeFailure({
    required String field,
    required Object error,
    StackTrace? stack,
    String category,
  });
}
