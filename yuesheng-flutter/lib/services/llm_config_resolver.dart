// ─────────────────────────────────────────────────────────────
// LLM 配置解析器（ADR-C91 批次 D-1 多账号）
//
// 生产组装注入 LlmClient.configLoader：
//   默认账号优先 → 无可用账号配置时回退旧单键（兼容未迁移），
//   旧键存在且无账号 → 惰性迁移为「默认」账号（幂等，迁移失败不阻断）。
// 迁移失败回退旧配置继续可用（回退安全，旧三键保留不删）。
// ─────────────────────────────────────────────────────────────

import '../data/database/database.dart';
import '../data/repositories/ai_account_repository.dart';
import '../data/repositories/app_state_repository.dart';
import 'llm_config_storage.dart';

/// 解析当前 LLM 配置（多账号优先，旧单键兼容）。
///
/// [legacyStorage] 可注入（测试）；null 时用真实 secure storage。
Future<LlmConfigValues?> resolveLlmConfig(
  AppDatabase db, {
  LlmConfigStorage? legacyStorage,
}) async {
  final storage = legacyStorage ?? LlmConfigStorage();
  final repo = AIAccountRepository(db);
  // 推理档位（用户可调思考开关）：无记录 → null → 标准档（不干预请求体）
  final tier = await AppStateRepository(db).getReasoningTier();

  // 1. 默认账号优先（含 key 完整才可用）
  final account = await repo.getDefaultAccountConfig();
  if (account != null) {
    return LlmConfigValues(
      apiKey: account.apiKey,
      baseUrl: account.baseUrl,
      model: account.model,
      reasoningTier: tier,
    );
  }

  // 2. 回退旧单键；若旧键存在且尚无账号 → 幂等迁移为默认账号
  final legacy = await storage.getLlmConfig();
  if (legacy == null) return null;
  final accounts = await repo.listAccounts();
  if (accounts.isEmpty) {
    try {
      await repo.createAccount(
        name: legacy.model,
        baseUrl: legacy.baseUrl,
        model: legacy.model,
        apiKey: legacy.apiKey,
        isDefault: true,
      );
    } catch (_) {
      // 迁移失败不阻断：本轮回退旧配置继续可用
    }
  }
  return LlmConfigValues(
    apiKey: legacy.apiKey,
    baseUrl: legacy.baseUrl,
    model: legacy.model,
    reasoningTier: tier,
  );
}

/// 是否已配置**任一**可用 LLM（默认账号优先，旧单键兼容回退）。
///
/// 「是否已配置」的**唯一判定入口**：设置页 / API 配置页 / 诊断入口 /
/// 聊天入口一律读这里，不再各自直读 `ai_accounts` 或旧单键存储
/// （双真源漂移根因：写账号表、读旧键，两处判定不同源）。
///
/// 返回 true = [resolveLlmConfig] 能解析出完整配置；false = 无可用账号且旧键缺失。
Future<bool> isLlmConfigured(
  AppDatabase db, {
  LlmConfigStorage? legacyStorage,
}) async => (await resolveLlmConfig(db, legacyStorage: legacyStorage)) != null;
