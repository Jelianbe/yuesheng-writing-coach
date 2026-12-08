// ─────────────────────────────────────────────────────────────
// diagnosis_save_gap — E 类静默缺口的内存态标记容器（T-20261207-07）
//
// 背景：诊断摘要卡插入失败 / 诊断写入失败时，失败卡本身也插不进库
// （storage_failed 被 onInsertFailed 吞），用户只剩「正文正常、没有卡」
// 的静默形态。本容器在进程内存里登记「哪条 assistant 消息对应的诊断
// 结果本轮没落库」，供消息流在正文气泡下方渲染内联提示。
//
// 语义边界：
//   · 内存态，不落库、不读库——整库不可写时提示照常可读（本卡存在的理由）；
//   · 不依赖 Riverpod：服务层可直接引用，依赖方向 services ← 上层装配不变；
//   · 重启即消失，与 failedMessageIds 同为 transient 标记，不伪装持久。
// ─────────────────────────────────────────────────────────────

/// 诊断结果未落库的内存态登记表：assistant 消息 id → 已登记。
class DiagnosisSaveGapStore {
  final Set<String> _messageIds = {};

  /// 登记某条消息对应的诊断结果本轮未落库（重复登记以最新为准）。
  void register(String messageId) => _messageIds.add(messageId);

  /// 该消息对应的诊断结果本轮是否未落库。
  bool contains(String messageId) => _messageIds.contains(messageId);

  /// 已登记的消息 id 快照（测试 / 上层观测用，只读）。
  Set<String> get ids => Set.unmodifiable(_messageIds);

  /// 测试辅助：清空全部登记（不对外暴露写口之外的状态变更）。
  void clear() => _messageIds.clear();
}

/// 进程内单例。
final DiagnosisSaveGapStore diagnosisSaveGapStore = DiagnosisSaveGapStore();
