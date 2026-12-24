// ─────────────────────────────────────────────────────────────
// chat_observation_refresh_controller — 聊天页观察回填落定刷新控制器
//
// T-20261224-01（R-019 真分解）：原内联在 chat_page 的回填信号监听 +
// messageId 窗口去重 + 整批水合动作抽出为本控制器，page 只保留接线调用。
//
// 口径与 writing_coach_panel 宿主对齐：
//   · 事件驱动（信号 listen），不做周期轮询；
//   · 整批水合 listMessages → setMessages，不做行级 patch；
//   · 去重键 = messageId，窗口 kObservationBackfillCoalesceWindow；
//   · 非本会话 / 卸载态跳过。
//
// 依赖经 [ChatPageHost] 显式注入。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/session_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/chat_store.dart';
import '../../providers/observation_backfill_signal.dart';
import '../../providers/session_providers.dart';
import 'chat_page_host.dart';

/// 聊天页观察回填落定刷新动作。
class ChatObservationRefreshController {
  final ChatPageHost host;

  ChatObservationRefreshController(this.host);

  /// 去重窗口内，最近一次水合的摘要行 id 与时刻（毫秒）。
  String? _lastBackfillMessageId;
  int? _lastBackfillRefreshAtMs;

  /// 注册回填落定信号监听（在 page 的 `_registerListeners` 内调用一次）。
  void registerListen() {
    host.ref.listen<ObservationBackfillApplied?>(
      observationBackfillSignalProvider,
      (previous, next) {
        if (next == null) return;
        _refresh(next);
      },
    );
  }

  /// 回填落定后整批水合当前会话消息；非本会话 / 去重窗口内重复事件跳过。
  void _refresh(ObservationBackfillApplied event) {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    final current = bootstrap?.sessionId;
    if (current != event.sessionId) return;
    if (!_shouldCoalesce(event.messageId)) return;
    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));
    sessionRepo.listMessages(event.sessionId).then((messages) {
      if (!host.mounted) return;
      if (host.ref.read(sessionBootstrapProvider).valueOrNull?.sessionId !=
          event.sessionId) {
        return;
      }
      host.ref.read(chatStoreProvider.notifier).setMessages(messages);
    });
  }

  /// 去重：同一 messageId 在 [kObservationBackfillCoalesceWindow] 内的
  /// 重复事件合并；不同摘要行不受窗口压制。
  bool _shouldCoalesce(String messageId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _lastBackfillRefreshAtMs;
    if (_lastBackfillMessageId == messageId &&
        last != null &&
        now - last < kObservationBackfillCoalesceWindow.inMilliseconds) {
      return false;
    }
    _lastBackfillMessageId = messageId;
    _lastBackfillRefreshAtMs = now;
    return true;
  }
}
