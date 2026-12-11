// ─────────────────────────────────────────────────────────────
// LLM 协议载体（DTO）—— 从 `services/llm_client.dart` 剥出（结构债 `T-20261209-05` C1-1）
//
// 只有「形状」没有「行为」：这些类型只承载 OpenAI 兼容协议的请求/响应结构，
// 不含任何网络、重试、熔断、记账逻辑。剥出来的目的不是好看，是让
// `llm_client.dart` 里剩下的**只有链路代码**（1269 → 约 1150 行），
// 以后改链路时不必在一屏 DTO 里翻检。
//
// 兼容约束：`services/llm_client.dart` 继续 `export` 本文件同名类型，
// 既有 `import 'llm_client.dart'` 的调用点**一行都不用改**。
// ─────────────────────────────────────────────────────────────

/// 多模态内容块（OpenAI Chat Completions content blocks，C144 I1）。
///
/// 仅作序列化载体：
/// - [ChatContentBlock.text]：普通文本块 `{type:text,text:...}`
/// - [ChatContentBlock.imageUrl]：图片块 `{type:image_url,image_url:{url:...}}`，
///   url 为 `data:<mime>;base64,...`（本地图片不外传公网 URL）
///
/// R-009/R-027：本类型**不携带任何「看图总结/评判」指令文本**——图片只作
/// 作者引用材料挂到消息，教学解读仍走既有诊断口径，零新增 prompt 面。
class ChatContentBlock {
  final String type; // 'text' | 'image_url'
  final String text;
  final String imageUrl;

  const ChatContentBlock.text(this.text) : type = 'text', imageUrl = '';

  const ChatContentBlock.imageUrl(this.imageUrl)
    : type = 'image_url',
      text = '';

  Map<String, dynamic> toJson() {
    if (type == 'image_url') {
      return {
        'type': 'image_url',
        'image_url': <String, dynamic>{'url': imageUrl},
      };
    }
    return {'type': 'text', 'text': text};
  }
}

/// 聊天消息（OpenAI ChatMessage 格式）
class ChatMessage {
  final String role; // 'user' | 'assistant' | 'system'
  final String content;

  /// 多模态内容块（C144 I1）。null/空 = 纯文本形态，[toJson] 输出与改造前
  /// **逐字节一致**（既有请求体锚点测试不受影响）；非空时 content 序列化为
  /// content blocks 数组（text / image_url）。
  final List<ChatContentBlock>? contentBlocks;

  const ChatMessage({
    required this.role,
    required this.content,
    this.contentBlocks,
  });

  Map<String, dynamic> toJson() {
    if (contentBlocks != null && contentBlocks!.isNotEmpty) {
      return {
        'role': role,
        'content': contentBlocks!.map((b) => b.toJson()).toList(),
      };
    }
    return {'role': role, 'content': content};
  }
}

/// 流式响应回调的单帧
class LlmStreamResponse {
  final String content;
  final bool isDone;
  const LlmStreamResponse({required this.content, required this.isDone});
}

/// 非流式响应完整结果（ADR-C88 观测增强）。
///
/// 除正文外一并带回 `finish_reason`：仅凭正文无法区分「模型没输出」与
/// 「输出被 max_tokens 截断」，二者在快速观察链路上的归因与处置不同
/// （前者查 prompt/解析，后者查输出预算）。
class ChatCompletionResult {
  /// 消息正文（可能为空串）
  final String content;

  /// OpenAI 兼容协议的结束原因：stop / length / tool_calls / content_filter…
  /// 端点未返回时为 null。
  final String? finishReason;

  const ChatCompletionResult({required this.content, this.finishReason});

  /// `finish_reason == 'length'` → 命中 max_tokens 上限，内容不完整。
  bool get isTruncated => finishReason == 'length';
}

/// 测试连接结果
class TestConnectionResult {
  final bool success;
  final String message;
  final int? latencyMs;
  const TestConnectionResult({
    required this.success,
    required this.message,
    this.latencyMs,
  });
}
