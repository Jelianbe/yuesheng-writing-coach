// ─────────────────────────────────────────────────────────────
// whats_new_dialog — 更新公告呈现（T-20261206-07）
//
// 只负责渲染传入的条目；文案真源是 assets/changelog.json，
// 本文件不持有任何公告文案（AC3）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../data/repositories/app_state_repository.dart';
import '../services/changelog_service.dart';
import '../theme/app_typography.dart';

/// 展示更新公告对话框（纯渲染，内容来自 [items]）。
Future<void> showWhatsNewDialog(
  BuildContext context, {
  required String version,
  required List<String> items,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('更新了什么', style: ctx.text.titleLg),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('版本 $version', style: ctx.text.caption),
            const SizedBox(height: 12),
            for (final item in items) ...[
              Text('· $item', style: ctx.text.body),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          style: FilledButton.styleFrom(
            backgroundColor: ctx.palette.primary,
            foregroundColor: ctx.palette.onPrimary,
          ),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

/// 首启入口：需要展示时弹公告，关闭后由 [maybeShowChangelogOnce] 写回已见版本。
Future<bool> maybeShowWhatsNewOnce(
  BuildContext context,
  AppStateRepository appState, {
  required Changelog changelog,
  required String currentVersion,
}) {
  return maybeShowChangelogOnce(
    appState: appState,
    changelog: changelog,
    currentVersion: currentVersion,
    onShow: (items) =>
        showWhatsNewDialog(context, version: currentVersion, items: items),
  );
}
