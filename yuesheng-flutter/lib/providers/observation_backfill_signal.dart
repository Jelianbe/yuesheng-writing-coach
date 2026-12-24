// ─────────────────────────────────────────────────────────────
// observation_backfill_signal — T-20261224-01 观察回填后置脏信号
//
// 范式对齐 growth_dirty_signal.dart：回填行落库成功后置脏一个内存态信号，
// 读取侧（chat 面 / 教练面板面两个宿主）ref.listen 后走既有整批水合。
//
// 边界：
//   · 信号只承载「哪条摘要行、哪个会话已落定」，不带业务数据回 service；
//   · service 层不 import providers（依赖方向 services ← 上层装配），事件由
//     handler/backfill 经注入回调交到 provider 层，再由本件置脏；
//   · 内存态、不落库、不进 schema；无定时器、无 stream 广播（AC2 事件驱动）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 同一 messageId 在该窗口内的重复事件合并成一次水合（300–500ms 取值区间内
// 取中值 400ms；窗口内不发第二次 listMessages，避免连续回填抖动）。
const Duration kObservationBackfillCoalesceWindow = Duration(milliseconds: 400);

/// 一条回填落定记录（内存态，transient）。
class ObservationBackfillApplied {
  /// 被回填的 diagnosis_summary 消息 id
  final String messageId;

  /// 所属会话 id（读取侧据此判断是否是本面板当前会话）
  final String sessionId;

  /// 置脏时刻（毫秒时间戳）
  final int issuedAtMs;

  const ObservationBackfillApplied({
    required this.messageId,
    required this.sessionId,
    required this.issuedAtMs,
  });
}

/// 回填落定信号：latest record 置脏即通知读取侧。null = 尚未发生。
final observationBackfillSignalProvider =
    StateProvider<ObservationBackfillApplied?>((ref) => null);

/// 回填行落库成功（present 或 unavailable 均已落库）后置脏。
///
/// 写入一律经 `ref.read(observationBackfillSignalProvider.notifier).state = ...`：
/// Provider 闭包用 ProviderRef，宿主/控制器用 WidgetRef，二者均可 read。
/// 信号为内存态、不落库；取不到 notifier 属卸载态，调用方按需降级留痕。
ObservationBackfillApplied observationBackfillRecord({
  required String messageId,
  required String sessionId,
}) => ObservationBackfillApplied(
  messageId: messageId,
  sessionId: sessionId,
  issuedAtMs: DateTime.now().millisecondsSinceEpoch,
);
