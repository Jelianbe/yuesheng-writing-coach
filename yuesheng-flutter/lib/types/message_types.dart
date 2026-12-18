// ─────────────────────────────────────────────────────────────
// MessageTypes — 消息类型字面量（messageType 为 TEXT 自由取值，无 CHECK 约束）
//
// 边界复位批（2026-12-18）：`kNoviceMessageType` 原在
// `features/onboarding/novice_mode_guide.dart`、`kDiagnosisFailedType` 原在
// `features/chat/failure_round_scope.dart`。services 层的
// `message_history_filter.dart` / `failure_round_hydration.dart` 需要它们，
// 而 services 不得依赖 features ⇒ 下沉到类型层，features 反向引用。
//
// 两个常量都是**词汇**（不是知识库内容），放类型层不引入任何编译单元负担。
// ─────────────────────────────────────────────────────────────

/// 纯新手模式消息的 messageType 标记（C123）。
///
/// 新手问答（AI 固定引导 + 学员三字段采集回答）落库时打此标记：
/// - **UI 消息列表仍全量显示**（message_card_dispatcher 白名单未命中 → 回退普通气泡）；
/// - **喂 LLM 的诊断上下文在 `_loadSessionContext` 处剔除**，
///   避免把采集问答当学员真实写作文本混入后续真实诊断。
/// messageType 为 TEXT 自由取值（无 CHECK 约束），加此值零 schema 迁移。
const String kNoviceMessageType = 'novice_chat';

/// 诊断失败卡片的消息类型（与 message_card_service 落库口径一致）。
const String kDiagnosisFailedType = 'diagnosis_failed';
