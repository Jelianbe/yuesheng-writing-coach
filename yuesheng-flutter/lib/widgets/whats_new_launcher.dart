// ─────────────────────────────────────────────────────────────
// whats_new_launcher — 冷启动后的更新公告接线（T-20261206-07）
//
// 保持 main.dart ≤ 300 行（R-019 文件级上限）：把「读平台版本 → 读资产 →
// 等主壳挂载 → 弹一次 → 写回」的编排集中在这里；判定与写回真源在
// changelog_service.dart。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../data/repositories/app_state_repository.dart';
import '../services/changelog_service.dart';
import 'whats_new_dialog.dart';

/// 触发一次更新公告检查（不阻塞调用方；任何失败静默为「不展示」）。
void runWhatsNewCheck(
  GlobalKey<NavigatorState> navigatorKey,
  AppStateRepository appState,
) {
  unawaited(_run(navigatorKey, appState));
}

Future<void> _run(
  GlobalKey<NavigatorState> navigatorKey,
  AppStateRepository appState,
) async {
  try {
    final info = await PackageInfo.fromPlatform();
    final changelog = await loadChangelog();
    // 主壳 MaterialApp.router 在下一帧才挂载，先等帧再取 Navigator context
    await WidgetsBinding.instance.endOfFrame;
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    await maybeShowWhatsNewOnce(
      ctx,
      appState,
      changelog: changelog,
      currentVersion: info.version,
    );
  } catch (e) {
    // 公告失败绝不阻断启动（AC5）
    debugPrint('[Changelog] 更新公告检查失败（不阻断启动）: $e');
  }
}
