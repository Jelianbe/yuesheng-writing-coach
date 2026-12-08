// ─────────────────────────────────────────────────────────────
// DiagnosisSaveGapNotice — E 类静默缺口内联提示（T-20261207-07）
//
// 形态对齐既有系统内联条 [FactBatchCard]：消息流内由系统渲染的窄条，
// 非 AI 协议输出；不另起通知体系，也不复用 4s 自动消失的 SendFailureBar
// （本提示是持久内联态，语义与瞬时错误条不同）。
//
// 数据 = 内存态登记表（diagnosis_save_gap.dart），不落库；文案单一真源
// 在 svc_copy.dart。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/svc_copy.dart';
import '../theme/app_typography.dart';

/// 「本轮诊断结果未保存」内联提示条。
class DiagnosisSaveGapNotice extends StatelessWidget {
  const DiagnosisSaveGapNotice({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Material(
        color: context.palette.dangerBg,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline,
                size: 14,
                color: context.palette.danger,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                kDiagnosisSaveGapNotice,
                style: context.text.caption.copyWith(
                  color: context.palette.danger,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
