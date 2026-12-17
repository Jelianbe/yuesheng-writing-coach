// ─────────────────────────────────────────────────────────────
// app_state_quick_prompt_ops — app_state 的首屏建议提示词开关读写
//
// 拆出为 extension 以避开 R-019 文件行数上限（app_state_repository 已近上限）。
// key 规约：quick_prompt_suggestions_enabled → '1'/'0'（缺省视为开）。
// ─────────────────────────────────────────────────────────────

import 'app_state_repository.dart';

extension AppStateQuickPromptOps on AppStateRepository {
  /// 读取首屏建议提示词开关（默认开）
  Future<bool> getQuickPromptSuggestionsEnabled() async {
    final raw = await getValue('quick_prompt_suggestions_enabled');
    return raw != '0';
  }

  /// 保存首屏建议提示词开关
  Future<void> setQuickPromptSuggestionsEnabled(bool on) async {
    await setValue('quick_prompt_suggestions_enabled', on ? '1' : '0');
  }
}
