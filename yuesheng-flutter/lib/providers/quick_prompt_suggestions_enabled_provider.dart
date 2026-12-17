// ─────────────────────────────────────────────────────────────
// quick_prompt_suggestions_enabled_provider — 首屏建议提示词开关共享真源
//
// 背景：T-20261213-07 D 方案 v2 的空会话首屏建议卡区，默认开启，
// 设置页「对话体验」可关。开关状态写 app_state 键
// `quick_prompt_suggestions_enabled`（'1'/'0'，缺省视为开启）。
// 模式对齐 reasoning_tier_provider：hydrate 幂等、写操作乐观更新 + 落库 +
// 失败回滚，聊天页与设置页同源。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/app_state_quick_prompt_ops.dart';
import '../data/repositories/app_state_repository.dart';
import 'app_providers.dart';

const String kQuickPromptSuggestionsEnabledKey =
    'quick_prompt_suggestions_enabled';

class QuickPromptSuggestionsEnabledNotifier extends Notifier<bool> {
  bool _hydrated = false;

  @override
  bool build() => true;

  /// 从 app_state 水合开关（幂等；聊天页与设置页首帧均可调用）。
  Future<void> hydrate() async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      state = await repo.getQuickPromptSuggestionsEnabled();
    } catch (_) {
      // 读失败保持默认开启：只影响空会话建议区，不阻塞聊天链路
    }
  }

  /// 显式切换：乐观更新 → 落库 → 失败回滚并返回 false。
  Future<bool> setEnabled(bool enabled) async {
    final prev = state;
    state = enabled;
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      await repo.setQuickPromptSuggestionsEnabled(enabled);
      return true;
    } catch (_) {
      state = prev;
      return false;
    }
  }
}

final quickPromptSuggestionsEnabledProvider =
    NotifierProvider<QuickPromptSuggestionsEnabledNotifier, bool>(
      QuickPromptSuggestionsEnabledNotifier.new,
    );
