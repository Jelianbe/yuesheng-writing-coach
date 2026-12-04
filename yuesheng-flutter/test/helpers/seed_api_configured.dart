// ─────────────────────────────────────────────────────────────
// seed_api_configured — 给测试一份「已配置 API」的现场（T-20261204-15）
//
// 【为什么需要】
//   2026-12-04 之前，各 widget 测试靠 `setApiConfigHintSeen(true)` 把 C2 一次性
//   引导「短路」掉，从而让发送/诊断链路继续跑。
//   舰长 2026-12-04 裁「甲案 + 删」后：
//     ① 引导改为**每次**触发，`api_config_hint_seen` 不再是闸门 ⇒ 短路失效；
//     ② 诊断入口新增「无 key 且无平台通道 ⇒ 只提示、不发起请求」守卫 ⇒
//        没有可用配置的测试会停在守卫上，断言全红；
//     ③ 引导/守卫都会读 secure storage（flutter_secure_storage），testWidgets
//        下**未 mock 的平台通道会永久挂起**（见 mock_secure_storage.dart:4-11）。
//
// 【为什么必须建真实账号行】
//   引导的判据是 `AIAccountRepository.getDefaultAccountConfig() != null`
//   （ADR-C121-2 单一真源 = ai_accounts 行 + secure storage 的 key 表）。
//   只塞旧单键（seedConfigured）会让引导仍判「未配」而弹窗，把用例挡在模态框后。
//   `createAccount` 会同时写行与 key 表 ⇒ 引导与守卫都判「已配」。
//
// 【反向用法】想让用例处于「无 key 无通道」态，只需再 `MockSecureStorage()..install()`
//   覆盖掉本替身：key 表读不到 ⇒ getDefaultAccountConfig 返回 null（有行也无 key）。
//   见 writing_coach_panel_test.dart 的 L-A 用例。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/ai_account_repository.dart';

import 'mock_secure_storage.dart';

/// 装 secure storage 替身 + 建一个「账号 + key 齐全」的默认账号。
///
/// 替身在本用例结束时自动卸载（内部 `addTearDown`）。
Future<void> seedApiConfigured(AppDatabase db) async {
  final storage = MockSecureStorage()..install();
  addTearDown(storage.uninstall);
  await AIAccountRepository(db).createAccount(
    name: 'test',
    baseUrl: 'https://api.example.com',
    model: 'test-model',
    apiKey: 'sk-test-key',
  );
}
