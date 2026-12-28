import 'shared_constants.dart';

// ─────────────────────────────────────────────────────────────
// svc_copy — L-SVC 层用户可见话术单一真源（R-027 任务 A · 2026-10-13）
//
// 背景：D7 溯源发现服务层「失败/稍后重试/再试」族、LLM 错误码→用户文案、
// 熔断/流式超时/兜底提示散落在 llm_error_codes / llm_circuit_breaker /
// stream_guard / editor_service / message_assembly_service /
// diagnosis_flow_handler / progress_service 等多处手抄，且 recycle 族与
// llm_error_codes rateLimited 用「再试」、其余用「重试」——同一 App 两种收尾。
//
// 本文件 = L-SVC 层唯一真源：
//   - 统一模板 kOperationFailed(action, {next})：「$action失败，请稍后重试…」
//     统一用「重试」，消灭「再试」；
//   - LLM 错误码 → 用户可操作文案辅助（llm_error_codes.dart 组合消费）；
//   - 熔断开路 / 流式两段超时 / 编辑观察兜底 / 会话缺失 / 空输出占位 /
//     学习报告尾等服务层生成消息的文案常量与参数化函数。
//
// 边界：
//   - 只收「用户可见」话术；error_logs 内部留痕文案（captureError 的
//     message/context）、debugPrint、注入链 prompt 片段不进本文件；
//   - 严重度 L1-L3 / 教学状态徽标等枚举→中文映射归 L-UI
//     （ui_copy / teaching_labels），不在本层；
//   - 字符串逐字保持既有行为（既有回归测试按原文冻结），改的是「落点」。
// ─────────────────────────────────────────────────────────────

/// 统一「操作失败」模板：$action失败，请稍后重试[$next]。
///
/// 全 App 统一收尾「请稍后重试」，消灭「请稍后再试」变体。
/// [next] 为可选追加句（如「请到设置页检查」），调用方按需拼。
String kOperationFailed(String action, {String? next}) =>
    '$action失败，请稍后重试${next ?? ''}';

// ── LLM 错误码 → 用户可操作文案（llm_error_codes.dart 组合消费）──

/// 请求超时（[seconds] 秒无响应）。
String kLlmTimeoutMessage(int seconds) => '请求超时（$seconds秒无响应），请稍后重试';

/// 网络连接失败。
const String kLlmNetworkMessage = '网络连接失败，请检查网络后重试';

/// API Key 无效或已过期。
const String kLlmUnauthorizedMessage = 'API Key 无效或已过期，请到设置页检查';

/// 请求过于频繁（限流）。统一「重试」——原 llm_error_codes 误写「再试」。
const String kLlmRateLimitedMessage = '请求过于频繁，请稍后重试';

/// 服务端异常（HTTP [status]）。
String kLlmServerMessage(int? status) => '服务端异常（HTTP $status），请稍后重试';

/// 请求被拒绝（HTTP 400）。
const String kLlmInvalidRequestMessage = '请求被拒绝（HTTP 400），请检查模型名称与请求参数';

// ── 熔断开路（llm_circuit_breaker.dart 消费）──

/// 熔断开路提示：连续失败熔断，[seconds] 秒后自动恢复。
String kCircuitOpenMessage(int seconds) => '服务暂时不可用（连续失败熔断），$seconds 秒后自动恢复';

// ── 流式两段超时（stream_guard.dart 消费）──

/// 首字已到达后的空闲断流提示。
String kStreamIdleInterruptMessage(int seconds) =>
    '模型响应中断（超过 $seconds 秒未收到新内容）';

/// 首字到达前的连接超时提示。
String kStreamConnectTimeoutMessage(int seconds) =>
    '模型响应超时（超过 $seconds 秒未返回首个字符）';

/// 已投递内容但未收到结束标记（对端主动关流）：内容可能不完整。
const String kStreamTruncatedMessage = '回复中断（未收到结束标记），这条内容可能不完整';

/// 断流半截行 / 失败条上的「重试」按钮标签（与 SendFailureBar 同源）。
const String kRetryButtonLabel = '重试';

// ── 服务层兜底 / 异常提示 ──

/// 编辑观察统一兜底（API/解析/校验失败时给用户，取消除外）。
const String kEditorObservationFailed = '审稿通过，但生成编辑观察失败，请稍后重试';

/// 会话不存在或已被删除（过期会话 ID 直写时抛给 UI）。
const String kSessionMissingReopen = '会话不存在或已被删除，请重新打开教练面板';

/// 空输出占位（S4b）：数据已落库但模型没给文字点评时的诚实说明。
///
/// [syndromeCount] 非空 = 有诊断块；否则按大纲实体 [entityCount] 分型。
String kEmptyContentSavedNotice({int? syndromeCount, int? entityCount}) {
  final saved = syndromeCount != null
      ? '诊断数据已保存（$syndromeCount 条症候）'
      : '大纲实体已保存（${entityCount ?? 0} 条）';
  return '$saved，但这次教练没有附上文字点评——通常是网络或模型临时故障。';
}

/// 诊断空输出硬兜底（FIX-1 留痕路径；优先走 [kEmptyContentSavedNotice]）。
/// 2026-11-15（§4-196 变更登记 · `T-20261115-06`）：原文案「诊断完成」在失败路径上
/// 会把「没诊断成」说成「已完成」（FIX-1 真机证据：诊断结果无落库，用户只见四字），
/// 改为诚实告知未拿到结论 + 两个可操作下一步，与 [kEmptyContentSavedNotice] 同范式。
const String kDiagnosisEmptyFallback = '这次没拿到可读的诊断结论，可以再说一句，或者换个说法再试一次';

/// E 类静默缺口（T-20261207-07）：诊断摘要卡插入失败 / 诊断写入失败、
/// 失败卡也插不进时，正文气泡下方的内存态内联提示。
///
/// 「结果」二字不可省：既要覆盖 `parse_failed`（没出结果），也要覆盖
/// `empty_match`（结果是零症候、但摘卡片没落）；说「诊断未保存」在后者
/// 场景归因不符。
const String kDiagnosisSaveGapNotice = '本轮诊断结果未保存';

/// 无源诊断原因三态（只陈述事实 + 原因，不给判词、不评好坏）。
enum NoSourceReason {
  /// 这本书还没有正文（空书 / 全空正文，范围 runner 前置拦截）。
  noManuscriptBody,

  /// 该章正文不足门槛字数（章级诊断字数前置拦截）。
  chapterUnderMinLength,

  /// 未取到章节正文（来源闸 / 摘要卡：有诊断块但本轮无正文、无全文）。
  chapterBodyUnavailable,
}

String _noSourceReasonText(NoSourceReason reason) => switch (reason) {
  NoSourceReason.noManuscriptBody => '这本书还没有正文',
  NoSourceReason.chapterUnderMinLength =>
    '该章正文不足 ${UILimits.diagnosisWordThreshold} 字',
  NoSourceReason.chapterBodyUnavailable => '未取到章节正文',
};

/// 无源诊断统一占位：事实 + 原因，不给判词。
///
/// 三处入口复用同一模板：范围空书提示（[NoSourceReason.noManuscriptBody]）、
/// 章级字数门槛 snack（[NoSourceReason.chapterUnderMinLength]）、来源闸空回复兜底
/// 与摘要卡无源句（[NoSourceReason.chapterBodyUnavailable]）。
String kDiagnosisNoSourceNotice(NoSourceReason reason) =>
    '这一轮没读到可诊断的正文（${_noSourceReasonText(reason)}），未开始诊断。';

// ── 诊断失败原因码 → 用户可见短语（卡 B · R-027 已批：release 短语 / debug 拼码）──
//
// 口径（与 `chat_page_sections.dart:201` 既有的 kDebugMode 范式一致）：
//   · release 只显示中文短语，机器码不上屏；
//   · debug 由渲染层拼成「短语（码）」，本表不含码。
//
// ★ `empty_match` 一条**不在失败卡与错误条使用**：它是成功语义（零症候），
//   其用户可见表达已由摘要卡的「本次未发现显著问题」承担（`diagnosis_flow_handler.dart:1419`）。
//   保留该条只为日志导出与将来「零症候」提示复用，防止两处各写一遍。
const Map<String, String> kDiagnosisFailurePhrases = {
  'llm_call_failed': '模型调用失败',
  'parse_failed': '诊断解析失败',
  'empty_match': '未识别到症候',
  'timeout': '请求超时',
  'unknown': '未知原因',
  'storage_failed': '数据保存失败',
  // T-20261221-03 D3：空流（请求成功但零内容），独立于网络/配置调用失败。
  'empty_stream': '模型这次没有返回内容，请重试',
  // T-20261224-19 关4：坏帧空流（下发了帧但解析不出）——与真空流分开。
  'sse_bad_json': '模型返回的数据无法解析，请重试',
};

/// 原因码 → 中文短语。未登记的码 / null 一律回落「未知原因」，
/// **不返回 null**：调用方要拿它直接渲染，null 会在 UI 层变成空白。
String diagnosisFailurePhrase(String? reason) =>
    kDiagnosisFailurePhrases[reason] ?? kDiagnosisFailurePhrases['unknown']!;
