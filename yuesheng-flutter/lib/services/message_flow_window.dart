// MessageFlowWindow — 流程窗口簇（E 簇）独立类（T-20261215-04 批 1 真分解）
//
// 自 `message_assembly_service.dart` 的 E 簇逐字搬出为**独立类 + 构造注入**
// （ADR-0004 R-3 既定路径）：
//   `observeBridgeEntry` / `resolveFlowWindow` / `observeAndResolveFlow`。
//
// 为什么是独立类而非 extension / part：
//   - extension 是「跨对象访问私有成员」的绕行形态（G-18 `diagnosis_history_probe.dart`
//     即因宿主贴近上限被逼出 extension）；本类不读写宿主任何私有成员——
//     需要的心流判定依赖与「上次发送时刻」状态经构造期注入（焦点对象 + 读写回调）。
//   - 依赖方向单向：本库只依赖 `chat_service_diagnosis_focus` / `chat_gates`
//     / `chat_message_types` / `diagnosis_repository` / `teaching_types`，
//     **不 import `message_assembly_service.dart`** ⇒ 无环。
//
// 零行为变更：三方法体逐字搬入，仅把宿主的 `_diagnosisFocus` / `_readLastSendAt`
// / `_writeLastSendAt` 改为本类构造期字段 `diagnosisFocus` / `readLastSendAt`
// / `writeLastSendAt`；返回类型用结构 record（与宿主 `FlowWindowResult` typedef 同型）。
// 等价值矩阵：test/services/t20261216_04_message_assembly_matrix_test.dart。
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart'
    show ActiveProblemView;
import 'package:writingcoach/services/chat_gates.dart' show isInFlow;
import 'package:writingcoach/services/chat_message_types.dart'
    show SendMessageOptions;
import 'package:writingcoach/services/chat_service_diagnosis_focus.dart'
    show ChatServiceDiagnosisFocus;
import 'package:writingcoach/types/teaching_types.dart'
    show TeachingPhase, TeachingSubphase;

/// 流程窗口判定所需的会话上下文快照（字段名与宿主 `LoadedContextResult` 对齐，
/// 使 [MessageFlowWindow.observeAndResolveFlow] 方法体与搬出前逐字一致）。
typedef FlowWindowSnapshot = ({
  TeachingSubphase? currentSubphase,
  TeachingPhase effectivePhase,
  List<ActiveProblemView> activeProblems,
});

/// 流程窗口簇：桥接观测 + Teacher 升级阀 / 心流窗口判定 + 记录本轮发送时刻。
class MessageFlowWindow {
  MessageFlowWindow({
    required this.diagnosisFocus,
    required this.readLastSendAt,
    required this.writeLastSendAt,
  });

  /// 升级阀判定（`shouldBypassFlowWindow`）的提供者。
  final ChatServiceDiagnosisFocus diagnosisFocus;

  /// 读「最近一次用户消息发送时刻（秒）」——读回调，所有权留在宿主。
  final int? Function(String sessionId) readLastSendAt;

  /// 写「最近一次用户消息发送时刻（秒）」——写回调，所有权留在宿主。
  final void Function(String sessionId, int nowAtSec) writeLastSendAt;

  /// 桥接入口观测（仅训练阶段打一行；非practice 直接返回）。
  void observeBridgeEntry(
    String sessionId,
    TeachingSubphase? currentSubphase,
    TeachingPhase phase,
    List<ActiveProblemView> activeProblems,
  ) {
    if (currentSubphase != TeachingSubphase.practice) return;
    debugPrint(
      '[Bridge] 训练阶段进入 | sessionId=$sessionId '
      '| phase=${phase.value} | subphase=practice '
      '| activeProblems=${activeProblems.length}',
    );
  }

  /// Teacher 升级阀 + 心流窗口判定（批次1 O1 / 批次59，R-019 拆出）。
  Future<({bool flowBypassed, bool rapidFire})> resolveFlowWindow(
    String sessionId,
    List<ActiveProblemView> activeProblems,
    int? lastEditorEditAtSec,
    int nowAtSec,
    String content,
  ) async {
    final flowBypassed = await diagnosisFocus.shouldBypassFlowWindow(
      sessionId,
      activeProblems,
    );
    final rapidFire = isInFlow(
      lastSendAtSec: readLastSendAt(sessionId),
      lastEditorEditAtSec: lastEditorEditAtSec,
      nowAtSec: nowAtSec,
      bypassFlowWindow: flowBypassed,
      // 批次6（6.8 M4）：求助关键词（不会/怎么/卡住了/没思路）命中
      // → 绕过心流抑制，主动求助及时反馈
      helpSignal: content,
    );
    return (flowBypassed: flowBypassed, rapidFire: rapidFire);
  }

  /// 桥接观测 + 升级阀/心流窗口判定 + 记录本轮发送时刻。
  Future<({bool flowBypassed, bool rapidFire})> observeAndResolveFlow({
    required String sessionId,
    required String content,
    required SendMessageOptions options,
    required FlowWindowSnapshot loaded,
    required int nowAtSec,
  }) async {
    observeBridgeEntry(
      sessionId,
      loaded.currentSubphase,
      loaded.effectivePhase,
      loaded.activeProblems,
    );
    final flow = await resolveFlowWindow(
      sessionId,
      loaded.activeProblems,
      options.lastEditorEditAtSec,
      nowAtSec,
      content,
    );
    writeLastSendAt(sessionId, nowAtSec);
    return flow;
  }
}
