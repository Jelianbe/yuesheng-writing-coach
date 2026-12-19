// ─────────────────────────────────────────────────────────────
// WritingCoachPanel 的展示型 Widget（独立类，正常 import，无 part）
//
// R-019 真分解：从 _WritingCoachPanelState 抽出的纯展示组件——
//   WritingCoachButtonRow    按钮行（诊断本章 | ⋮ 菜单：快速观察 | ✕ 关闭）
//   WritingCoachInputBar     输入栏（TextField + 发送/停止按钮）
// 所有状态与回调都通过构造参数显式传入，不隐式依赖任何 State 私有成员。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_theme.dart';
import '../../providers/chat_store.dart';
import '../../config/app_palette.dart';
import '../../widgets/send_failure_bar.dart';

/// 发送失败错误条装配（写作面板侧；重试 / 清错回调由宿主注入）。
Widget buildPanelErrorBar(
  ChatState chatState,
  VoidCallback? onRetry,
  VoidCallback onDismiss,
) {
  return SendFailureBar(
    debugError: chatState.error!,
    reason: chatState.errorReason,
    onRetry: onRetry,
    onDismiss: onDismiss,
  );
}

/// 按钮行：诊断本章（主按钮）| ⋮ 溢出菜单（快速观察）| 关闭 ✕（右）
///
/// D5-A：流式/诊断中时禁用按钮，避免重复触发。
/// 批次69（A7 双通道）：「快速观察」= 实时通道（轻 prompt，Editor 观察），
/// 入口由直出按钮收进 ⋮ 溢出菜单，能力与回调零改动。
class WritingCoachButtonRow extends StatelessWidget {
  final bool isStreaming;
  final VoidCallback onObserve;
  final VoidCallback onDiagnose;
  final VoidCallback onClose;

  const WritingCoachButtonRow({
    super.key,
    required this.isStreaming,
    required this.onObserve,
    required this.onDiagnose,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    // 批次82 P0-④：侧栏宽度受限 → 收紧按钮内边距，避免窄屏溢出
    final btnStyle = TextButton.styleFrom(
      // X-039-Batch1：8→sm
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final diagnoseColor = isStreaming
        ? context.palette.disabledText
        : context.palette.primary;
    return Row(
      children: [
        TextButton.icon(
          style: btnStyle,
          onPressed: isStreaming ? null : onDiagnose,
          icon: Icon(Icons.analytics_outlined, color: diagnoseColor),
          label: Text(
            '诊断本章',
            style: TextStyle(fontSize: 13, color: diagnoseColor),
          ),
        ),
        const Spacer(),
        PopupMenuButton<String>(
          enabled: !isStreaming,
          icon: Icon(Icons.more_vert, color: context.palette.primary),
          onSelected: (_) => onObserve(),
          itemBuilder: (context) => [
            PopupMenuItem<String>(
              value: 'observe',
              child: Row(
                children: [
                  Icon(Icons.bolt, color: context.palette.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    '快速观察',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.palette.primary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        IconButton(icon: const Icon(Icons.close), onPressed: onClose),
      ],
    );
  }
}

/// 输入栏：TextField + 发送/停止按钮，回车发送
///
/// ADR-C87：流式进行中发送按钮变「停止生成」按钮（对齐主流 AI 对话）。
class WritingCoachInputBar extends StatelessWidget {
  final ChatState chatState;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onSend;
  final VoidCallback onStop;

  const WritingCoachInputBar({
    super.key,
    required this.chatState,
    required this.controller,
    required this.focusNode,
    required this.onSend,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    // P1-7 修复：键盘弹起时输入栏需要加上 viewInsets.bottom 的 padding，
    // 否则输入栏会被键盘完全顶出可视区。
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      // X-039-Batch1：16→lg / 8→sm / +bottomInset（动态值，不令牌）
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.sm + bottomInset,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.palette.borderLight)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(
                hintText: '问教练...',
                border: OutlineInputBorder(
                  // X-039-Batch1：24→xl
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  // X-039-Batch1：16→lg / 10→smx
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildSendStopButton(context),
        ],
      ),
    );
  }

  /// ADR-C87：发送 / 停止生成按钮（流式进行中切换为停止，可中止生成）。
  Widget _buildSendStopButton(BuildContext context) {
    return IconButton(
      icon: chatState.isStreaming
          ? Icon(Icons.stop, color: context.palette.primary)
          : Icon(Icons.send, color: context.palette.primary),
      tooltip: chatState.isStreaming ? '停止生成' : '发送',
      onPressed: chatState.isStreaming ? onStop : onSend,
    );
  }
}
