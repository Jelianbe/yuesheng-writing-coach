// ─────────────────────────────────────────────────────────────
// api_config_nudge — 使用 AI 功能时的「配置 API」引导（C2）
//
// 背景：免费测试模式会在「未配置 API」时自动走离线示例（不报错、不提示），
// 导致新手实测时「看不见 API 配置教学」（ADR 2026-09-25 侦察结论）。
// 本 helper 在用户**每次**发起真实请求（对话 / 诊断）且未配 API 时提示，
// 指向「设置 → API」。已配则静默跳过。
//
// 单一真源判据（与免费测试模式同源，不新造）：
//   - AIAccountRepository.getDefaultAccountConfig() == null  ⇔ 未完整配置
// 触发策略 = **每次**（T-20261204-15 · 舰长 2026-12-04 裁「甲案 + 删」）：
// 一次性闸门已摘，本 helper 不再读写 `app_state.api_config_hint_seen`
// （引导页「跳过」仍会写该 key，现无读者；KV 表无需迁移）。
// 本 helper 只负责提示，是否阻断由调用方判定。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/database/database.dart';
import '../../data/repositories/ai_account_repository.dart';
import '../../router/app_routes.dart';
import '../../services/llm_config_storage.dart';
import '../../services/platform_quota_channel.dart';

/// 免费模式守卫谓词（T-20261204-15）：这次请求是否**必然落到离线示例**。
///
/// 无 key（[cfg] == null）**且** 无平台通道（[platform] == null）⇒ 请求无处可去
/// ⇒ 调用方应只提示、不发起。
///
/// 【为什么独立成公开谓词】为了让「只判 `cfg == null`」这种错法能被单测直接照红：
/// 只判 cfg 会把 web 访客的**平台垫付真诊断**一起挡掉 —— 那是
/// `platform_quota_channel.dart:3-6` / `DECISIONS §4-488 ③` 已裁的受控例外：
/// 无 key 但有平台通道时，请求真发出去、真有结果。
/// 手机端无通道恒为 null（`platform_quota_dispatch.dart:39-43`），故手机端等价于只判 cfg。
bool isFreeModeDeadEnd({
  required LlmConfigValues? cfg,
  required PlatformQuotaChannel? platform,
}) => cfg == null && platform == null;

/// 在对话 / 诊断里发起真实请求、且未配 API 时提示（**每次**都提示）。
///
/// 判据（满足即不弹）：已配置 API。
/// 行为：〔去设置〕→ 深链「设置 → API」；〔稍后〕→ 仅关闭对话框。
Future<void> maybeShowApiConfigNudge(
  BuildContext context,
  AppDatabase db,
) async {
  // ADR-C121-2：判据与设置页保存同源（ai_accounts 表默认账号 + secure storage key），
  // 修复「已保存仍弹未配置」（旧判据 LlmConfigStorage 与新表双轨漂移）。
  final configured =
      await AIAccountRepository(db).getDefaultAccountConfig() != null;
  if (configured) return;
  // 先判挂载再弹：context 已卸载时不做任何事（对话框也无处可挂）。
  if (!context.mounted) return;
  final goSettings = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('还未配置 AI 服务商 API'),
      content: const Text(
        '本应用需接入你自己的 AI 服务商 API，才能做真实诊断与教学。\n\n'
        '去「设置 → API」填入 Key / Base URL / 模型，即可解锁完整功能。',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('去设置'),
        ),
      ],
    ),
  );
  if (goSettings == true && context.mounted) {
    unawaited(context.push(AppRoutes.settings));
  }
}
