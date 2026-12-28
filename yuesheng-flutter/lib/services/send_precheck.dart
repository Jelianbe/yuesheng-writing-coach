// ─────────────────────────────────────────────────────────────
// send_precheck — 发送前可执行性判定（本地、纯函数、零模型零 API）
//
// 判据只有一条：把消息里所有 @ 引用 span 剥掉后 trim 为空 ⇒ 「只引用没说话」。
// 不做语义理解、不调意图分类、不打模型；@ span 位置复用 MentionParser 现有
// 解析结果（ParsedMention.raw），不改 mention_parser 本身。
// ─────────────────────────────────────────────────────────────

import '../contracts/mention_capability.dart';

/// 发送前可执行性判定结果。
class SendPrecheckResult {
  /// 只有 @ 引用、剥掉引用后正文为空 ⇒ true。
  final bool refOnly;

  /// 输入框原文（「先聊聊」按纯聊天直发时回传）。
  final String rawText;

  /// 剥掉所有 @ 引用 span 并 trim 后的正文。
  final String body;

  /// 本次解析出的引用（原样回传，供三按钮复用）。
  final List<ParsedMention> refs;

  const SendPrecheckResult({
    required this.refOnly,
    required this.rawText,
    required this.body,
    required this.refs,
  });
}

/// 纯函数：剥掉 @ 引用后正文为空 ⇒ [SendPrecheckResult.refOnly] = true。
///
/// [refs] 为 mention_parser 现有解析结果；[rawText] 为输入框原文。
/// 无引用时不算 refOnly（纯空文本由既有 `text.isEmpty` 守卫处理）。
SendPrecheckResult evaluate({
  required String rawText,
  required List<ParsedMention> refs,
}) {
  var body = rawText;
  for (final m in refs) {
    body = body.replaceFirst(m.raw, '');
  }
  final trimmed = body.trim();
  return SendPrecheckResult(
    refOnly: refs.isNotEmpty && trimmed.isEmpty,
    rawText: rawText,
    body: trimmed,
    refs: refs,
  );
}
