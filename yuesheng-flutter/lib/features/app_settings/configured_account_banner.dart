// ─────────────────────────────────────────────────────────────
// ConfiguredAccountBanner — API 配置页「已配置态」顶部条（T-20261221-03 D1）
//
// 把 API 配置页保存/设默认后由警告条切换到此的顶部条抽成可复用 widget，
// 样式逐字沿用原 `api_config_page.dart` 内联实现（主色软底 + 主色描边）。
// 不在横幅回显 API Key；无独立名称时 name 取模型名（与 createAccount 口径一致）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';

/// 已配置态顶部条：当前账号 · 模型 · Base URL。
class ConfiguredAccountBanner extends StatelessWidget {
  /// 账号展示名（无独立名称时由调用方传模型名）。
  final String name;

  /// 当前模型名。
  final String model;

  /// 当前 Base URL。
  final String baseUrl;

  const ConfiguredAccountBanner({
    super.key,
    required this.name,
    required this.model,
    required this.baseUrl,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.palette.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: context.palette.primary),
      ),
      child: Text(
        '当前账号：$name · $model · $baseUrl',
        style: TextStyle(fontSize: 13, color: context.palette.primary),
      ),
    );
  }
}
