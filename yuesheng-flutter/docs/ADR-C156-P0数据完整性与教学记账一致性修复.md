# ADR-C156 · P0 数据完整性与教学记账一致性修复

- **状态**：已批准施工（舰长 2026-11-29「做吧」，并选择「只修 3 条 P0」）
- **日期**：2026-11-29
- **影响面**：`lib/data/repositories/app_state_repository.dart`、`lib/services/chat_message_types.dart`、`lib/features/chat/chat_teaching_controller.dart`、`lib/services/message_assembly_service.dart`、`lib/services/prompt_assembly_service.dart`、`lib/services/message_injector.dart`、`lib/services/diagnosis_injection_service.dart`、`lib/services/diagnosis_flow_handler.dart`、`lib/services/evaluation_service.dart`、新增 `lib/services/mastery_gate.dart`、对应测试与 `lib/providers/session_providers.dart`
- **不涉及**：prompt 文本、教学资料正文、DB schema、用户可见文案、主题、路由、P1/P2 审计项

---

## 1. 问题

独立审计确认三条 P0：

1. `getCustomCoachPersonas` 把任意单个元素解析失败升级为整表空列表；下一次保存按空表覆写，全部自定义教练可丢失。
2. `submitPractice` 只提交正文，不携带 `PracticeTask.syndromeId`；训练注入与落库 ID 来自 focus resolver，可能练 P003 却记 P001。
3. `mastered + resolve` 有三条写回路径：`MessageInjector`、`DiagnosisFlowHandler`、`EvaluationService`。只有评估路径检查自评证据，另外两条可绕过门槛。

## 2. 裁定

### 2.1 损坏数据只丢坏元素，不丢整表

- JSON 顶层可解码为 List 时，逐元素解码；非 Map 或字段类型错误的元素记 `logDecodeFailure` 后跳过，保留其余有效元素。
- JSON 顶层损坏或不是 List 时，记日志后**抛错**，不能伪装成空列表。写路径因此 fail-closed，不会覆写原始 KV。
- 部分损坏后保存：有效元素 + 新元素正常写回；坏元素被丢弃，其他自定义教练不丢。

### 2.2 训练任务 ID 是一等显式输入

- `SendMessageOptions` 新增可选 `trainingSyndromeId`，仅训练提交路径设置。
- `submitPractice` 在清空任务前读取 `activePracticeTask.syndromeId`，显式传入发送上下文。
- `PromptAssemblyService.injectContext` 将该 ID 传给 `MessageInjector.injectDiagnosisLock`；非空时优先于 AI focus 与用户文本解析，返回给训练结果落库。
- 显式 ID 不在活跃集合时仍保留该 ID 用于记账，但不伪造对应活跃症候的注入上下文。

### 2.3 掌握与解锁只走统一证据门

- 新增 `MasteryGate`，封装现有四放行路径与低分拦截语义：仓储 null、无记录、查询失败、无自评放行；有自评则按解释/信心/近迁移三维门判定。
- `MessageInjector`、`DiagnosisFlowHandler`、`EvaluationService` 均调用同一 `MasteryGate`，禁止旁路。
- 训练自评随当前训练结果一次性落库；`teaching_history` 先写、`training_results` 后写，再执行 FSM 重评估，保证证据门能读到本轮自评。

## 3. 备选与否决

- **只在 UI 层校验**：无法覆盖旧数据、直接 Repository 调用与并发写入，否决。
- **只在落库处改 ID**：prompt 仍可能注入错误症候，否决。
- **复制三份证据门**：必然再次漂移，否决。
- **新增数据库列或迁移**：三个 P0 均不需要，否决。

## 4. 验收

- 坏数组元素不导致有效教练丢失；顶层损坏时保存抛错且原 KV 不变。
- P001/P003 同时活跃且 focus=P001 时，从 P003 开练，发送选项、注入返回与 `training_results.syndromeId` 均为 P003。
- 同一 mastered 候选 + 低分自评下，三条路径均保持 active/consolidating；高自评与无自评仍按原语义放行。
- 定向测试先红后绿；全量门禁 rc=0；独立复核通过。

## 5. 回滚

单提交回滚本次 ADR、实现与测试。无 DB schema 或数据迁移，回滚不涉及用户数据变换。
