// ─────────────────────────────────────────────────────────────
// SendFailureBar — 发送失败瞬时错误条（聊天面 / 写作面板共用单一真源）
//
// 设计真源：`.ai/team/runs/2026-12-08-卡B-诊断失败态设计规格.md` §3.2 / §3.3
// （差异清单 #9 #10 #11 #12 #17）。
//
// 行为口径：
//   · 文案：debug 形态上屏原始异常；release 有原因码 → diagnosisFailurePhrase
//     短语；无原因码（会话缺失等路径）→ 发送操作失败兜底句。
//   · 驻留 AppMotion.durationErrorBarDwell 后自动清除；手动关闭 / 点重试同路径清错。
//   · 存在可重试目标（[onRetry] 非空）时右端显示「重试」——storage_failed
//     整库不可写、失败卡物理不存在时，这是唯一动作出口。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../config/app_motion.dart';
import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/svc_copy.dart';
import '../theme/app_typography.dart';

/// 发送失败瞬时错误条。
///
/// 不隐式依赖任何 store：清除 / 重试均经构造回调注入，聊天面与写作面板各自
/// 接自己的 store 与重试链路，避免两处手抄再次漂移。
class SendFailureBar extends StatefulWidget {
  /// 原始异常文本（仅 debug 形态上屏；release 不落机器码）。
  final String debugError;

  /// 失败原因码（`kDiagnosisFailureReasons` 之一；null = 无码路径）。
  final String? reason;

  /// 重试回调；null ⇒ 不渲染「重试」按钮。
  final VoidCallback? onRetry;

  /// 关闭 / 清除错误回调（驻留到期、手动关闭、点重试后均走此路径）。
  final VoidCallback onDismiss;

  /// 是否在 debug 形态上屏原始异常。显式入参只为让 widget 测试能在同进程内
  /// 断言 release 形态（flutter test 下 kDebugMode 恒真，无法切换）。
  final bool debugShowRawError;

  const SendFailureBar({
    super.key,
    required this.debugError,
    this.reason,
    this.onRetry,
    required this.onDismiss,
    this.debugShowRawError = kDebugMode,
  });

  @override
  State<SendFailureBar> createState() => _SendFailureBarState();
}

class _SendFailureBarState extends State<SendFailureBar> {
  Timer? _dwellTimer;

  @override
  void initState() {
    super.initState();
    _dwellTimer = Timer(AppMotion.durationErrorBarDwell, widget.onDismiss);
  }

  @override
  void dispose() {
    _dwellTimer?.cancel();
    super.dispose();
  }

  /// 可见文案：debug 直显异常；release 按原因码映射短语，无码回落兜底句。
  String get _visibleText {
    if (widget.debugShowRawError) return widget.debugError;
    final reason = widget.reason;
    if (reason != null) return diagnosisFailurePhrase(reason);
    return kOperationFailed('发送');
  }

  void _onRetry() {
    widget.onRetry?.call();
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      color: context.palette.dangerBg,
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: context.palette.danger),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              _visibleText,
              style: context.text.subBody.copyWith(
                color: context.palette.danger,
              ),
            ),
          ),
          if (widget.onRetry != null)
            TextButton(
              onPressed: _onRetry,
              style: TextButton.styleFrom(
                foregroundColor: context.palette.danger,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('重试'),
            ),
          IconButton(
            icon: const Icon(Icons.close, size: 16),
            color: context.palette.danger,
            onPressed: widget.onDismiss,
          ),
        ],
      ),
    );
  }
}
