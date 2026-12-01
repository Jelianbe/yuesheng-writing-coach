// ─────────────────────────────────────────────────────────────
// growth_dirty_signal — 成长面「写后置脏」唯一写入入口（T-20261201-02 D1-c）
//
// 为什么独立成件（不塞进 growth_providers.dart）：
//   卡 §三 R2 明确 `growth_providers.dart` 是 D1-a / D1-c / D4 的共同写入面、
//   不得并行。D1-a（读侧 listen）已在该文件施工，本件若同处落笔即写冲突；
//   置脏的职责也确实与「状态定义」无关。
//
// 为什么不在 Repository / Service 层：
//   仓储层全仓 0 处 `import '../providers/'`（实测 grep 命中 0），`ref` 只在
//   UI / 控制器层可用。置脏点一律落在控制器层，不打破依赖方向。
//
// 语义：state++ ⇒ 读取侧 `ref.listen` 感知 previous != next ⇒ 重载成长数据。
//   重复自增安全（多一次重载），漏自增才是缺陷（页面停在旧数字）。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/decode_guard.dart';
import '../types/teaching_types.dart' show TrainingResult;
import 'growth_providers.dart';

/// 训练落库 / 诊断落库之后，通知成长面数据已过期（写后置脏）。
///
/// [ref] 必须是**控制器持有的 WidgetRef**（`host.ref`）；仅在 UI / 控制器层调用。
///
/// 失败不阻断主链：置脏只是刷新信号，取不到 notifier（容器已 dispose / 宿主
/// 已卸载）时业务流程不得因此中断。**不是空 catch** —— 走 [logSilentDegrade]
/// 落 error_logs（R-028 留痕要求）。
void markGrowthDirty(WidgetRef ref) {
  try {
    ref.read(growthRefreshSignalProvider.notifier).state++;
  } catch (e, s) {
    logSilentDegrade(operation: 'markGrowthDirty', error: e, stack: s);
  }
}

/// 包装训练结果回调：**先转交、等写入真落地、再置脏**（训练结果已由 handler 先落库）。
///
/// 为什么做成包装而不是在每个 `onTrainingResult:` 处写闭包：
/// `chat_teaching_controller.dart` / `writing_coach_panel_chat_runner.dart`
/// 均已顶到 R-019 文件级 300 行上限附近，展开式闭包会把调用点从 1 行撑到 4 行。
/// 包装后调用点仍是 1 行，且「置脏」语义单点单测。
///
/// ★ 2026-12-01 D1′（本卡 §十一 F1 转修）：原实现是「先置脏、再转交」，而 [inner]
/// 里的落库写入是 **fire-and-forget** ⇒ 置脏触发的重载与写入**并行赛跑**，
/// 可能读到写入前的快照（叙事卡整卡消失 / 比对落后一轮，详见台账 §十一）。
/// 现在改为：**等 [inner] 返回的 Future 真完成，再置脏**。
///
/// 三条不变量（缺一即退化为原缺陷）：
///   ① **[inner] 体内必须 await 真正的 Future** —— 本函数只能等它返回的那个，
///      若 inner 自己把写入 fire-and-forget 掉，这里 await 到的只是一个空壳；
///   ② **置脏必须在 await 之后** —— 放在之前等于没改；
///   ③ **主链不得被拖慢** —— 故用 `unawaited`，对 `void Function` 调用方立即返回。
///
/// 类型说明（实测确认，勿再误以为要改契约）：返回类型仍是
/// `void Function(TrainingResult)`，`async` 闭包可以赋给它 ——
/// `dart analyze` 零 issue。**不需要**把 `onTrainingResult`
/// 改成 `FutureOr<void> Function(...)`（`chat_message_types.dart:33` 一字不动）。
///
/// 异常：`inner` 抛错**不上抛**、不阻断置脏 —— 用 [logSilentDegrade] 留痕。
/// 理由与 `decode_guard.dart` 同族：这条链在 `diagnosis_flow_handler.dart:1605`
/// 的 try **之外**，上抛会一路飘到 `chat_service.dart:841` 的
/// `_handleSendError` → `setError()`，把用户已上屏的文字抹掉（撞 R-009）。
void Function(TrainingResult) growthDirtyTrainingCallback(
  WidgetRef ref,
  FutureOr<void> Function(TrainingResult)? inner,
) => (result) {
  unawaited(_runThenMarkDirty(ref, inner, result));
};

/// [growthDirtyTrainingCallback] 的异步体：先等写入，再置脏，异常留痕不上抛。
Future<void> _runThenMarkDirty(
  WidgetRef ref,
  FutureOr<void> Function(TrainingResult)? inner,
  TrainingResult result,
) async {
  try {
    await inner?.call(result);
  } catch (e, s) {
    // 写入失败不是置脏的前提 —— 部分写入也需要刷新；留痕即可。
    logSilentDegrade(
      operation: 'growthDirtyTrainingCallback',
      error: e,
      stack: s,
    );
  } finally {
    markGrowthDirty(ref);
  }
}
