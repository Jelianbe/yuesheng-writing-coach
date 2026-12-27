// ─────────────────────────────────────────────────────────────
// privacy_notice_page — 隐私与费用说明（应用内可读一页）
//
// 与首启弹窗共用同一套正文（[privacyNoticeLines]）；设置页常驻入口打开本页。
// 文案不写技术黑话：说清「文本发给谁 / 费用谁出 / 数据留在哪 / 怎么反馈」。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../theme/app_typography.dart';
import 'privacy_notice_dialog.dart';

class PrivacyNoticePage extends StatelessWidget {
  final bool isWeb;

  const PrivacyNoticePage({super.key, required this.isWeb});

  /// 便捷打开：推入全屏路由。
  static Future<void> show(BuildContext context, {required bool isWeb}) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PrivacyNoticePage(isWeb: isWeb)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = privacyNoticeLines(isWeb: isWeb);
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('隐私与费用说明'),
        backgroundColor: context.palette.background,
        foregroundColor: context.palette.textPrimary,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('开始之前，请了解下面几点', style: context.text.titleLg),
          const SizedBox(height: 16),
          for (var i = 0; i < lines.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            Text(lines[i], style: context.text.body),
          ],
          const SizedBox(height: 24),
          Text(
            '说明：诊断与练习记录仅保存在本机；导出功能由你主动触发，'
            '是否对外发送文件由你决定。',
            style: context.text.caption,
          ),
        ],
      ),
    );
  }
}
