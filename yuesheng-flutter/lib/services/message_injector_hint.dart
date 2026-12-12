// ─────────────────────────────────────────────────────────────
// message_injector_hint — 尾部意图与颗粒度提示支（C1-5 第 3 批下沉）
//
// 从 message_injector.dart 逐字位移：L1 意图向量（每 session 最近 3 次意图
// 滚动窗口）、回复颗粒度控制（长话短说/详细点）、P031 前提层承接教学上下文。
// 本批只改文件边界：不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:writingcoach/services/intent_classifier.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/premise_trigger.dart'
    show maybeInjectPremiseTeaching;

/// 尾部提示持有者：承载每轮必变的意图向量、颗粒度提示与前提层承接段。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class TrailingHintInjectionSupport {
  /// 批次63（B62b）：L1 意图向量——每个 session 最近 3 次交互意图
  final Map<String, List<String>> _recentIntentsBySession = {};

  /// 5.0.1：意图分类（最近 3 次向量）
  void injectUserIntentVector({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
  }) {
    final intent = classifyUserIntent(content);
    final recentIntents = _recentIntentsBySession.putIfAbsent(
      sessionId,
      () => [],
    );
    recentIntents.add(intent.value);
    if (recentIntents.length > 3) recentIntents.removeAt(0);
    final intentNote = buildIntentInstruction(intent, recentIntents);
    if (intentNote != null) {
      messages.add(ChatMessage(role: 'system', content: intentNote));
    }
  }

  /// 5.0.2：颗粒度控制（长话短说/详细点时注入）
  void injectReplyDetailGuidance({
    required String content,
    required List<ChatMessage> messages,
  }) {
    final detailNote = buildReplyDetailInstruction(detectReplyDetail(content));
    if (detailNote != null) {
      messages.add(ChatMessage(role: 'system', content: detailNote));
    }
  }

  /// T-20261110-13：P031 前提层承接（甲裁定）——题材关键词命中轮注入
  /// 教学上下文（非诊断触发，G1 诊断优先判据在 premise_trigger 内）。
  void injectPremiseTeaching({
    required String content,
    required List<ChatMessage> messages,
  }) {
    maybeInjectPremiseTeaching(content: content, messages: messages);
  }
}
