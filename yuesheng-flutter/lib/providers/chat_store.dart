// ─────────────────────────────────────────────────────────────
// chat_store — 聊天状态管理
// 复刻 yuesheng-android/src/store/chat-store.ts
//
// 管理状态：
//   - currentSessionId：当前会话 ID
//   - messages：消息列表（已持久化的）
//   - isStreaming：是否正在接收 LLM 流式回复
//   - streamingContent：流式累加的临时内容（完成后清空）
//   - error：最近一次错误（UI 显示用）
//   - failedMessageIds：发送失败的消息 ID 集合（纯内存状态，不持久化）
//   - truncatedMessageIds：未见结束标记的消息 ID 集合。判定源自 ADR-0010（内存态），
//     ADR-0011 起落库到 messages.truncated，重启 / 切会话回来仍在（见 setMessages 水合）
//
// 状态转换契约：
//   setStreaming(true)  → 清空 streamingContent + 清空 error
//   appendStreamingContent(delta) → 累加到 streamingContent
//   completeStreaming(msg) → 追加 msg 到 messages + 重置流式状态
//   setError(err) → 设置 error + 标记最后一条 user 消息为 failed + 重置 isStreaming
//   markMessageFailed(msgId) → 加入 failedMessageIds
//   clearMessagesFailed(ids) → 从 failedMessageIds 移除（单条/批量）
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/database.dart';
import '../services/failure_round_scope.dart' show hydrateFailedUserIds;
import '../services/send_precheck.dart' show SendPrecheckResult;

/// 聊天状态（不可变）
class ChatState {
  final String? currentSessionId;
  final List<Message> messages;
  final bool isStreaming;
  final String streamingContent;

  /// 批次49：流式阶段标签（诊断/评估等场景显示阶段化「思考中」文案；
  /// null = 默认「正在思考…」）
  final String? streamStageLabel;
  final String? error;

  /// 失败原因码（`kDiagnosisFailureReasons` 之一；null = 无码路径）。
  /// 错误条据此映射用户可见短语；与 [error] 同生同灭（clearError 一并清空）。
  final String? errorReason;
  final Set<String> failedMessageIds;

  /// 失败消息 id → 失败原因码（T-20261221-03 D3；纯内存态，不落库）。
  /// 气泡重试行据此映射分型短语；无码路径（null）回落通用兜底句。
  final Map<String, String> failureReasons;

  /// 未见结束标记（`[DONE]`）的 assistant 消息 id（ADR-0010）。
  final Set<String> truncatedMessageIds;

  /// 「只引用没说话」ephemeral 提示态：消息区就地出三选一按钮行；纯内存态，
  /// 不落库、不进消息表。null = 不显示。
  final SendPrecheckResult? refOnlyPrompt;

  /// 一次性标志：下一条消息按纯聊天直发（跳过 precheck 与范围分流守门），
  /// 消费后自动复位。纯内存态，不落库。
  final bool plainChatOnce;

  const ChatState({
    this.currentSessionId,
    this.messages = const [],
    this.isStreaming = false,
    this.streamingContent = '',
    this.streamStageLabel,
    this.error,
    this.errorReason,
    this.failedMessageIds = const {},
    this.failureReasons = const {},
    this.truncatedMessageIds = const {},
    this.refOnlyPrompt,
    this.plainChatOnce = false,
  });

  /// 判断消息是否发送失败
  bool isFailed(String messageId) => failedMessageIds.contains(messageId);

  /// 判断消息是否「内容可能不完整」（未见结束标记）
  bool isTruncated(String messageId) => truncatedMessageIds.contains(messageId);

  /// copyWith：可空字段无法用「传 null」表达清空（null 表示「不修改」），
  /// 故 error / streamStageLabel 各配一个独立的 clear 标志显式清空。
  ChatState copyWith({
    String? currentSessionId,
    List<Message>? messages,
    bool? isStreaming,
    String? streamingContent,
    String? streamStageLabel,
    String? error,
    String? errorReason,
    bool clearError = false,
    bool clearErrorReason = false,
    bool clearStreamStageLabel = false,
    Set<String>? failedMessageIds,
    Map<String, String>? failureReasons,
    Set<String>? truncatedMessageIds,
    SendPrecheckResult? refOnlyPrompt,
    bool clearRefOnlyPrompt = false,
    bool? plainChatOnce,
  }) {
    return ChatState(
      currentSessionId: currentSessionId ?? this.currentSessionId,
      messages: messages ?? this.messages,
      isStreaming: isStreaming ?? this.isStreaming,
      streamingContent: streamingContent ?? this.streamingContent,
      streamStageLabel: clearStreamStageLabel
          ? null
          : (streamStageLabel ?? this.streamStageLabel),
      error: clearError ? null : (error ?? this.error),
      errorReason: (clearError || clearErrorReason)
          ? null
          : (errorReason ?? this.errorReason),
      failedMessageIds: failedMessageIds ?? this.failedMessageIds,
      failureReasons: failureReasons ?? this.failureReasons,
      truncatedMessageIds: truncatedMessageIds ?? this.truncatedMessageIds,
      refOnlyPrompt: clearRefOnlyPrompt
          ? null
          : (refOnlyPrompt ?? this.refOnlyPrompt),
      plainChatOnce: plainChatOnce ?? this.plainChatOnce,
    );
  }
}

/// 聊天状态管理器
///
/// 状态转换见文件顶部注释。setStreaming/completeStreaming/setError
/// 均会重置流式相关字段，保证流式状态不残留。
class ChatStore extends StateNotifier<ChatState> {
  ChatStore() : super(const ChatState());

  void setSessionId(String sessionId) {
    if (sessionId == state.currentSessionId) return;
    // B14：切换会话时重置流式状态，避免跨会话 stream 泄漏
    // （A 会话流式进行中切到 B，isStreaming/streamingContent 不应残留到 B）
    //
    // CR-34：此前靠「手写重建 ChatState 时干脆不传这几个字段」来隐式重置。
    // 那是 CR-22 的同型写法——一旦 ChatState 新增字段，这里会静默丢弃它。
    // 改为 copyWith 显式重置，未提及的字段自动沿用原值。
    state = state.copyWith(
      currentSessionId: sessionId,
      isStreaming: false,
      streamingContent: '',
      clearStreamStageLabel: true,
      clearError: true,
      truncatedMessageIds: const {},
      clearRefOnlyPrompt: true,
    );
  }

  /// 整批替换消息列表（切会话 / 重进会话的入口）。
  ///
  /// ADR-0011：断流标记以 DB 为准重建 —— `messages.truncated != 0` 的行回到
  /// `truncatedMessageIds`，故重启后标记仍在。这是 chat / writing 两个对话面
  /// 共用的唯一入口，一处即可全链路生效；`setSessionId` 的清空逻辑不变
  /// （切会话先清，再由 `listMessages → setMessages` 重新水合）。
  void setMessages(List<Message> messages) {
    state = state.copyWith(
      messages: messages,
      truncatedMessageIds: {
        for (final m in messages)
          if (m.truncated != 0) m.id,
      },
      // AC4：持久态失败卡反推失败 user 行（严格相邻判据，见 failure_round_scope）。
      // 孤儿卡不标任何 user 行；不改 DB schema。
      failedMessageIds: hydrateFailedUserIds(messages),
      // DB 不存原因码，水合时清空内存态分型映射。
      failureReasons: const {},
    );
  }

  void addMessage(Message message) {
    state = state.copyWith(messages: [...state.messages, message]);
  }

  /// 从内存列表中移除消息（删除确认后调用）
  void removeMessage(String messageId) {
    state = state.copyWith(
      messages: state.messages.where((m) => m.id != messageId).toList(),
    );
  }

  /// 启动/停止流式：启动时清空 streamingContent + error
  ///
  /// 注意：仅用于启动（true）。停止流式应通过 completeStreaming 或 setError，
  /// 它们会同时处理消息追加或错误设置。
  ///
  /// CR-36：此处原注释写「直接 setStreaming(false) 也可用，但会保留
  /// streamingContent（需调用方手动清空）」——与实现相反：无论 true/false，
  /// streamingContent 都会被清空（PROBE-S1 实测）。已按实现更正注释，
  /// 否则调用方会误以为能拿回流式内容。
  ///
  /// [stageLabel] 批次49：流式阶段标签（诊断/评估等），null = 默认「正在思考…」。
  void setStreaming(bool streaming, {String? stageLabel}) {
    // CR-34：同上，改 copyWith 显式重置。streamStageLabel 的原语义是
    // `streaming ? stageLabel : null`——启动时若 stageLabel 为 null 也要重置
    // （不沿用上一轮的阶段标签），停止时恒为 null，故 clear 标志取
    // `!streaming || stageLabel == null`。
    state = state.copyWith(
      isStreaming: streaming,
      streamingContent: '',
      streamStageLabel: stageLabel,
      clearStreamStageLabel: !streaming || stageLabel == null,
      clearError: true,
    );
  }

  void appendStreamingContent(String delta) {
    state = state.copyWith(streamingContent: state.streamingContent + delta);
  }

  /// 仅更新流式阶段标签，不触碰 streamingContent（区别于 setStreaming——
  /// 后者会清空已输出的内容）。用于两段式流：主回复完成后 Teacher
  /// 建议阶段切换「正在生成教学建议…」，保留已显示的回复文本。
  void updateStreamingStageLabel(String? stageLabel) {
    state = state.copyWith(
      streamStageLabel: stageLabel,
      clearStreamStageLabel: stageLabel == null,
    );
  }

  /// 完成流式：追加 assistant 消息 + 重置流式状态
  void completeStreaming(Message assistantMessage) {
    // CR-34：同上，改 copyWith 显式重置（原写法漏传 streamStageLabel 依赖
    // 默认值取 null，同样会在新增字段时踩雷）。
    state = state.copyWith(
      messages: [...state.messages, assistantMessage],
      isStreaming: false,
      streamingContent: '',
      clearStreamStageLabel: true,
      clearError: true,
    );
  }

  /// 主动取消生成：重置流式状态但不标记消息失败（区别于 setError）。
  /// 用户主动中止是预期行为，不应把最后一条 user 消息标红、也不弹错误横幅，
  /// 让发送/识别这条链路干净地退回可继续输入的状态。
  void cancelStreaming() {
    state = state.copyWith(
      isStreaming: false,
      streamingContent: '',
      clearError: true,
    );
  }

  /// 最后一条 user 消息 id（无则 null）——`setError` / [markLastUserMessageFailed] 共用。
  String? _lastUserMessageId() {
    for (var i = state.messages.length - 1; i >= 0; i--) {
      if (state.messages[i].role == 'user') return state.messages[i].id;
    }
    return null;
  }

  /// 设置错误：标记最后一条 user 消息为 failed + 重置 isStreaming + 清空 streamingContent
  ///
  /// [reason] 为失败原因码（可选；null = 会话缺失等无码路径，错误条回落通用兜底文案）。
  void setError(String error, {String? reason}) {
    final failedId = _lastUserMessageId();
    final newFailedIds = failedId != null
        ? {...state.failedMessageIds, failedId}
        : state.failedMessageIds;
    final newReasons = {...state.failureReasons};
    if (failedId != null && reason != null) newReasons[failedId] = reason;

    state = state.copyWith(
      isStreaming: false,
      streamingContent: '',
      error: error,
      errorReason: reason,
      clearErrorReason: reason == null,
      failedMessageIds: newFailedIds,
      failureReasons: newReasons,
    );
  }

  /// 仅标记最后一条 user 消息失败，不设置 `error`（不弹错误条）。
  ///
  /// 卡 B：发送失败改由失败卡承载后，仍保留气泡内「点击重试」入口；`error`
  /// 字段是错误条的唯一开关，此处刻意不写，避免同一失败出现两个出口。
  /// [reason] 非空时登记进 [ChatState.failureReasons]，供气泡重试行分型。
  void markLastUserMessageFailed({String? reason}) {
    final failedId = _lastUserMessageId();
    final newReasons = {...state.failureReasons};
    if (failedId != null && reason != null) newReasons[failedId] = reason;
    state = state.copyWith(
      isStreaming: false,
      streamingContent: '',
      failedMessageIds: failedId != null
          ? {...state.failedMessageIds, failedId}
          : state.failedMessageIds,
      failureReasons: newReasons,
    );
  }

  /// 从失败集合中移除消息（重试收口：可传单条 id 或一批 id）。
  void clearMessagesFailed(Iterable<String> messageIds) {
    final newFailedIds = {...state.failedMessageIds}..removeAll(messageIds);
    final newReasons = {...state.failureReasons}
      ..removeWhere((id, _) => messageIds.contains(id));
    state = state.copyWith(
      failedMessageIds: newFailedIds,
      failureReasons: newReasons,
      clearError: true,
    );
  }

  /// 标记「内容可能不完整」（ADR-0010）：对端主动关流、未见 `[DONE]`。
  /// 只影响展示，**不动**已落库内容（区别于 setError）。
  void markMessageTruncated(String messageId) {
    state = state.copyWith(
      truncatedMessageIds: {...state.truncatedMessageIds, messageId},
    );
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  /// 挂「只引用没说话」三按钮提示态（ephemeral，不落库）。
  void showRefOnlyPrompt(SendPrecheckResult result) {
    state = state.copyWith(refOnlyPrompt: result);
  }

  /// 收起三按钮提示态（选了任一动作 / 切会话 / 正常发送后）。
  void clearRefOnlyPrompt() {
    state = state.copyWith(clearRefOnlyPrompt: true);
  }

  /// 标记下一条按纯聊天直发（「先聊聊」一次性旁路）。
  void markPlainChatOnce() => state = state.copyWith(plainChatOnce: true);

  /// 消费一次性纯聊天标志（发送链路读完即复位）。
  bool consumePlainChatOnce() {
    final once = state.plainChatOnce;
    if (once) state = state.copyWith(plainChatOnce: false);
    return once;
  }
}

final chatStoreProvider = StateNotifierProvider<ChatStore, ChatState>((ref) {
  return ChatStore();
});

/// 批次 13：成长页「写作诊断」选章后传递的待诊断章节 ID
///
/// 成长页选章 → 设置该值并切到对话 Tab → ChatPage 监听非空时自动发起诊断，
/// 完成后置回 null（对齐 RN /chat?startDiagnosis=true 参数语义）。
final pendingDiagnosisChapterProvider = StateProvider<String?>((ref) => null);

/// 批次 30：作品详情页「相关对话」点击后传递的待打开会话 ID
///
/// 相关对话 Tab 点击会话 → 设置该值并切到对话 Tab（/）→ ChatPage
/// 监听非空时调用 _handleSwitchSession 打开目标会话，随后置回 null
/// （对齐 pendingDiagnosisChapterProvider 交接模式）。
final pendingOpenSessionProvider = StateProvider<String?>((ref) => null);
