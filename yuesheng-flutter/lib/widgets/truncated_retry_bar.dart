// ─────────────────────────────────────────────────────────────
// TruncatedRetryBar — 断流半截行的提示 + 同屏重试入口（AC2）
//
// 为什么独立成文件：
//   R-019 存量超限文件（message_bubble / message_list）变胖容差 0 行，
//   重试按钮不能内联进气泡。提示条与按钮一起收口到本新文件，气泡只做
//   一次组件调用；列表层把重试回调同时喂给失败行与截断行（单行三元）。
//
// 行为口径：
//   · [onRetry] 为 null ⇒ 只显示文案，保持既有断流提示观感；
//   · [onRetry] 非 null ⇒ 同屏显示 ≥48dp 的「重试」按钮，样式对齐
//     SendFailureBar（同高、同圆角、同提示文案层级）；
//   · 文案与按钮标签均走 svc_copy 真源，不写裸色值 / 裸字号。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/svc_copy.dart';

/// 断流半截行提示条（含可选重试入口）。
class TruncatedRetryBar extends StatelessWidget {
  /// 提示正文；默认取 `kStreamTruncatedMessage`。
  final String text;

  /// 重试回调；null ⇒ 不渲染「重试」按钮。
  final VoidCallback? onRetry;

  const TruncatedRetryBar({
    super.key,
    this.text = kStreamTruncatedMessage,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xxs),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 12, color: context.palette.danger),
          const SizedBox(width: AppSpacing.xxs),
          Flexible(
            child: Text(
              text,
              style: AppTextStyles.microCaption.copyWith(
                color: context.palette.danger,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: context.palette.danger,
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(kRetryButtonLabel),
            ),
        ],
      ),
    );
  }
}
