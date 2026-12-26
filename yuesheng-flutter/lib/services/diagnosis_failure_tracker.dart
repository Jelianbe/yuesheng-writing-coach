// ─────────────────────────────────────────────────────────────
// diagnosis_failure_tracker — 诊断连续失败计数 + 失败卡 + 原因留痕
//
// 【为什么独立成类，而不是留在 DiagnosisFlowHandler 里】
//   ① **行数硬约束**：`diagnosis_flow_handler.dart` 已是 1820 行的存量超限文件，
//      门禁 5 的文件级判据（≤300 行，基线模式下**变胖容差 0 行**）不允许再加行。
//      本轮 A2 若把「计数 + 落日志 + 插卡」三件事内联回 handler，实测 +70 行 ⇒ 直接红。
//   ② **架构方向一致**：`tool/split_shape_baseline.json` 的 `plannedMigrations`
//      已为 handler 登记 U7「分阶段真分解（ADR-0004 R-3 独立类 + DI，不硬拆）」。
//      本类正是该方向的一步，**不是**用 extension / part 伪拆分。
//   ③ **状态可测**：计数 Map 此前是 handler 的私有字段，外部无法观测也无人能单测。
//      搬成独立类后可注入假 SessionRepository 直接断言「第几次失败插卡」。
//
// 【行为口径：零变化（这是本轮最重要的保证）】
//   · `success` 口径仍是 `diagnosis != null`，由调用方传入，本类**不重新判定**；
//   · 计数语义不变：`attempted && !success` 才 +1，成功清零，非诊断轮次不动；
//   · 失败卡插入时机不变：**每次**失败都插（首次也插），失败不影响主流程；
//   · `empty_match`（解析成功但零症候）**只观测、不计失败** —— 这是 A2 新增的
//     可见性，不改判定：它仍是成功（模型有效输出）。
// ─────────────────────────────────────────────────────────────

// 字段私有（_sessionRepo）+ 构造参数公开名（sessionRepo）是刻意的：
// 调用方不该看见下划线前缀，而字段不该公开。二者无法用 this._x 合并。
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:writingcoach/data/database/database.dart' show Message;
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_retry_archive.dart'
    show fingerprintOf;
import 'package:writingcoach/services/message_card_service.dart'
    show DiagnosisFailedCardPayload, insertDiagnosisFailedCard;

/// 发送失败：插一张失败卡并回读消息（卡 B，聊天面 / 写作面板共用）。
///
/// fire-and-forget：**落库不可用时退化为内存态失败卡**，保证「发送失败」始终
/// 有一个可读出口（原 4s 错误条被裁掉）；两种失败都只 `debugPrint` 留痕，
/// 不向上抛 —— 原始发送失败已由 `chat_service` 的 `recordSendFailureLog` 落库。
/// [replaceMessages] / [addMessage] 传各自 store 的同名方法，使本文件不依赖
/// UI / provider 层。
void recordSendFailureCard({
  required SessionRepository sessionRepo,
  required String sessionId,
  required String reason,
  required void Function(List<Message>) replaceMessages,
  required void Function(Message) addMessage,
}) {
  unawaited(() async {
    try {
      await insertDiagnosisFailedCard(
        sessionRepo,
        sessionId,
        1,
        reason: reason,
      );
      replaceMessages(await sessionRepo.listMessages(sessionId));
    } catch (e) {
      debugPrint('[SendFailureCard] 落库失败，改用内存态失败卡: $e');
      addMessage(_memoryFailureCard(sessionId, reason));
    }
  }());
}

/// 发送失败共用登记（T-20261224-11）：标记最后一条 user 消息失败 + 插失败卡 + 留痕 error_logs。
///
/// 对话面 / 诊断面两侧同调，避免两份登记实现漂移；原因码沿用在册
/// `kDiagnosisFailureReasons`，留痕 event=`diagnosis_failure`、path=`send`，
/// 与解析侧留痕同一事件键（`recordDiagnosisFailureLog` 为唯一真源）。
///
/// [markLastUserMessageFailed] 为调用方 store 的同名方法（避免本层反向依赖 provider）。
void recordSendFailureWithReason({
  required SessionRepository sessionRepo,
  required String sessionId,
  required String reason,
  required void Function(List<Message>) replaceMessages,
  required void Function(Message) addMessage,
  required void Function(String? reason) markLastUserMessageFailed,
}) {
  markLastUserMessageFailed(reason);
  recordSendFailureCard(
    sessionRepo: sessionRepo,
    sessionId: sessionId,
    reason: reason,
    replaceMessages: replaceMessages,
    addMessage: addMessage,
  );
  recordDiagnosisFailureLog(
    reason: reason,
    path: 'send',
    hasSession: sessionId.isNotEmpty,
  );
}

/// 内存态失败卡（落库不可写时唯一可上屏的形态，不写入数据库）。
Message _memoryFailureCard(String sessionId, String reason) => Message(
  id: 'local-diagnosis-failed-${DateTime.now().microsecondsSinceEpoch}',
  sessionId: sessionId,
  role: 'assistant',
  content: jsonEncode(
    DiagnosisFailedCardPayload(failureCount: 1, reason: reason).toJson(),
  ),
  timestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
  messageType: 'diagnosis_failed',
  truncated: 0,
);

/// 诊断失败跟踪器（B1 阈值门控 + A2 原因留痕）。
///
/// 由 `DiagnosisFlowHandler` 持有并委托；**不引入新依赖方向**
/// （只依赖 SessionRepository 与既有两个顶层函数）。
class DiagnosisFailureTracker {
  DiagnosisFailureTracker({required SessionRepository sessionRepo})
    : _sessionRepo = sessionRepo;

  final SessionRepository _sessionRepo;

  /// 连续失败计数（按 session 隔离；普通聊天不计入）。
  ///
  /// **每次**失败都插卡（首次也不例外）：否则用户只看到流式正文结束，
  /// 分不清「还在写」与「已失败」。卡内「额外提示」阈值仍由
  /// `UILimits.failureWarningThreshold` 在 widget 侧判（`diagnosis_failed_card.dart:83`）。
  final Map<String, int> _consecutiveFails = {};

  /// 读当前连续失败次数（测试与排查用；生产路径不依赖）。
  int consecutiveFailsOf(String sessionId) => _consecutiveFails[sessionId] ?? 0;

  /// 记录一轮诊断结果。
  ///
  /// [attempted] 表示该轮是否确实发起了诊断（AI 输出含 `[YS_DIAGNOSIS]` 块，
  /// 或走显式诊断链路 `commitDiagnosisFromContent`）。仅当 `attempted && !success`
  /// 才计为一次失败，普通聊天（解析为 null）不会误触发。
  ///
  /// [rejectReason] / [syndromeCount] 是 A2 新增的**可选**入参，只为让失败原因
  /// 落进内部日志；传参缺失 ⇒ 行为与改造前完全一致。
  Future<void> record({
    required String sessionId,
    required bool attempted,
    required bool success,
    String? rejectReason,
    int? syndromeCount,
    void Function(String stage, Object e, StackTrace s)? onInsertFailed,

    /// 回执 §28.5：二次校验（schema）不通过时的**首个出错字段名**。与 [rejectReason]
    /// 合成 `schema_invalid:<field>` —— 该路此前 `rejectReason=null` 且 `diagnosis=null`，
    /// `classifyParseOutcome` 归不了类，失败卡 reason 落到 `unknown`（垃圾桶）。
    String? schemaErrorField,

    /// `T-20261210-03` AC1：这一轮的 raw 响应全文（**只在失败分支用来算指纹**，
    /// 不落库、不进日志）。传 null ⇒ 两个指纹键不写（缺键不伪造）。
    String? failureContent,
  }) async {
    if (!attempted) return; // 非诊断轮次：不动计数
    // parser 已拒时用 parser 的拒因（更具体）；parser 放行但 schema 不过 ⇒ 用字段名。
    final reject =
        rejectReason ??
        (schemaErrorField == null || schemaErrorField.isEmpty
            ? null
            : 'schema_invalid:$schemaErrorField');
    final reason = classifyParseOutcome(
      rejectReason: reject,
      syndromeCount: syndromeCount,
    );
    if (success) {
      _consecutiveFails[sessionId] = 0;
      // A2：解析通过但一条症候都没匹配到 —— **只观测不计失败**（判定口径不变）。
      if (reason != null) {
        _log(sessionId: sessionId, reason: reason, path: 'parse');
      }
      return;
    }
    final count = (_consecutiveFails[sessionId] ?? 0) + 1;
    _consecutiveFails[sessionId] = count;
    await _emitFailure(
      sessionId: sessionId,
      count: count,
      reason: reason ?? kDiagnosisFailureUnknown,
      detail: reject,
      syndromeCount: syndromeCount,
      failureContent: failureContent,
      onInsertFailed: onInsertFailed,
    );
  }

  /// 失败落痕 + 插卡（R-019 真分解：职责独立于归类，**判定口径一字未改**）。
  Future<void> _emitFailure({
    required String sessionId,
    required int count,
    required String reason,
    String? detail,
    int? syndromeCount,
    String? failureContent,
    void Function(String stage, Object e, StackTrace s)? onInsertFailed,
  }) async {
    _log(
      sessionId: sessionId,
      reason: reason,
      path: 'parse',
      failureCount: count,
      detail: detail,
      syndromeCount: syndromeCount,
      failureContent: failureContent,
    );
    try {
      // 卡 B：失败卡带上原因码，与上面 `_log` 用**同一个值**（不另编一份）。
      await insertDiagnosisFailedCard(
        _sessionRepo,
        sessionId,
        count,
        reason: reason,
      );
    } catch (e, s) {
      // 插卡失败不阻断主流程（原逻辑一字未改：由调用方决定如何留痕）。
      onInsertFailed?.call('诊断失败卡插入失败不阻断主流程', e, s);
    }
  }

  /// 截断 / 传输层不完整返回登记（T-20261224-18）。
  ///
  /// 与 [record] 的分界：[record] 的 reason 由解析结果归类（parse_failed /
  /// empty_match）；本方法对应「流未见 `[DONE]` 即断连、半截正文被静默落库」的
  /// 传输层失败，reason 由调用方显式传入（复用在册既有码，不新造）。
  ///
  /// 行为：计数 +1 → 留痕（path=`send`）→ 插一张失败卡（重试入口载体）；
  /// 插卡失败不阻断主流程，与 [record] 同口径。
  Future<void> recordTransportFailure({
    required String sessionId,
    required String reason,
    String? failureContent,
    void Function(String stage, Object e, StackTrace s)? onInsertFailed,
    void Function(String reason)? onMarkLastUserFailed,
  }) async {
    final count = (_consecutiveFails[sessionId] ?? 0) + 1;
    _consecutiveFails[sessionId] = count;
    _log(
      sessionId: sessionId,
      reason: reason,
      path: 'send',
      failureCount: count,
      failureContent: failureContent,
    );
    // 复用发送侧既有失败卡重试口径：同步把最后一条 user 行标失败，
    // 卡上「重试」（retryLastFailed）才有锚点可回指；回调由调用方 store 注入。
    onMarkLastUserFailed?.call(reason);
    try {
      await insertDiagnosisFailedCard(
        _sessionRepo,
        sessionId,
        count,
        reason: reason,
      );
    } catch (e, s) {
      onInsertFailed?.call('诊断失败卡插入失败不阻断主流程', e, s);
    }
  }

  /// 落库留痕（形状真源在 `diagnosis_failure_reason.dart`，发送侧共用）。
  void _log({
    required String sessionId,
    required String reason,
    required String path,
    int? failureCount,
    String? detail,
    int? syndromeCount,
    String? failureContent,
  }) {
    // 指纹只在**失败分支经这里**算：成功分支不走 `_log(failureContent)`，
    // 于是不会为一次成功诊断 hash 数 KB 文本（零额外开销）。
    final fingerprint = failureContent == null
        ? null
        : fingerprintOf(failureContent);
    recordDiagnosisFailureLog(
      reason: reason,
      path: path,
      failureCount: failureCount,
      detail: detail,
      syndromeCount: syndromeCount,
      hasSession: sessionId.isNotEmpty,
      contentLen: fingerprint?.contentLen,
      prefixHash: fingerprint?.prefixHash,
    );
  }
}
