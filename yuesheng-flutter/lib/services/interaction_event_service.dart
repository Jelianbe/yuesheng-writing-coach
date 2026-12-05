// interaction_event_service.dart — App 端云端埋点（interaction_events INSERT）
//
// 【形态裁断来源】⑤ 探针 spike（§4-513）：Android 端纯 Dart HTTP（dart:io）
//   直连数据面 REST 写 interaction_events 成立（两写 201 + 云端回读 E1），
//   JS 桥 / WebView / 平台通道均不需要。本文件是该结论的正式接入。
//
// 【REST 形状（§4-513 考古 + 实测）】
//   POST {endpoint}/.cloud/database/rest/interaction_events
//   头: x-wb-webapp-access-key: {publishableKey} + Prefer: return=minimal
//   体: JSON 数组（PostgREST 语义，supabase-js .insert() 等效）
//   云端 CHECK：event_type ∈ {diagnosed, anchor_ack, exclusion,
//                             session_opened, training_completed, reflection_reviewed}；
//   source ∈ {web, app}（本服务恒 'app'）。
//
// 【配置源】复用 PlatformQuotaConfig（构建期 dart-define 注入）。
//   裸构建（无 WB_PLATFORM_ENDPOINT/KEY）⇒ isConfigured=false ⇒ record
//   跳过发送；首条事件打一次未配置告警（进程内去重），sender 仍 0 次；
//   埋点只在带 define 的构建里生效。
//
// 【隐私口径】对齐 web 先例（diagnose.html sendEvent 注释）：只传结构化
//   标识（症候 ID / 章节与消息 ID），**不传稿件文本**。
//
// 【失败语义】埋点失败不阻断：全路径 catch + debugPrint 留痕（对齐
//   `diagnosis_card.dart` anchor_ack 本地埋点先例），绝不向上抛。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:crypto/crypto.dart' as crypto;
import 'platform_quota_channel.dart';

/// 数据面 REST 路径（§4-513 实测口径；无代理前缀，App 直连）。
const String kInteractionEventsPath =
    '/.cloud/database/rest/interaction_events';

/// 一行云端埋点事件（行形状与 web `sendEvent` 逐字段同构，便于统一分析）。
class InteractionEventRow {
  /// 事件类型（云端 CHECK 白名单：diagnosed / anchor_ack / exclusion /
  /// session_opened / training_completed / reflection_reviewed）。
  final String eventType;

  /// 结构化标识载荷（不传稿件文本）。
  final Map<String, Object?> payload;

  /// 会话标识（与 web `session_tag` 同义，App 传 sessionId）。
  final String sessionTag;

  /// 客户端时间（ISO8601 UTC）。
  final String clientCreatedAt;

  const InteractionEventRow({
    required this.eventType,
    required this.payload,
    required this.sessionTag,
    required this.clientCreatedAt,
  });

  Map<String, Object?> toJson() => <String, Object?>{
    'event_type': eventType,
    'payload': payload,
    'source': 'app',
    'session_tag': sessionTag,
    'client_created_at': clientCreatedAt,
  };
}

/// 构造一行埋点（纯函数，可测）。[createdAtIso] 测试注入用，缺省取当前 UTC。
InteractionEventRow buildInteractionEventRow({
  required String eventType,
  required Map<String, Object?> payload,
  required String sessionTag,
  String? createdAtIso,
}) {
  return InteractionEventRow(
    eventType: eventType,
    payload: payload,
    sessionTag: sessionTag,
    clientCreatedAt: createdAtIso ?? DateTime.now().toUtc().toIso8601String(),
  );
}

/// HTTP 发送抽象（测试注入假 sender；默认实现走 dart:io）。
typedef InteractionEventSender =
    Future<int> Function(Uri uri, Map<String, String> headers, List<int> body);

/// App 端云端埋点服务（fire-and-forget，永不阻断主流程）。
class InteractionEventService {
  InteractionEventService._();

  static const String _kTag = '[interaction_event]';

  /// 测试注入口：VM 测试无 dart-define ⇒ 真值恒 false，
  /// 注入 true 才能走通 record → sender 全链。
  @visibleForTesting
  static bool? debugConfiguredOverride;

  /// 测试注入假 sender（null = 恢复默认 dart:io 实现）。
  @visibleForTesting
  static InteractionEventSender? debugSenderOverride;

  /// 测试注入口：VM 测试无 dart-define ⇒ endpoint/key 恒空串。
  @visibleForTesting
  static String? debugEndpointOverride;

  @visibleForTesting
  static String? debugKeyOverride;

  /// §4-516：匿名设备标识（设备内持久、可重置、非硬件/非账号）。
  /// 由启动期注入（见 2.3.4）；为 null 或空串时不发 `anon_id` ⇒ 该行不可归因。
  static String? anonId;

  /// 未配置告警进程内去重标志：同一进程只打一次，避免日志刷屏。
  static bool _notConfiguredWarned = false;

  /// 测试重置：告警标志跨用例会泄漏（K 用例断言恰一条，必须先复位）。
  @visibleForTesting
  static void resetNotConfiguredWarningForTest() {
    _notConfiguredWarned = false;
  }

  /// 配置齐全才启用；裸构建恒 false ⇒ record 跳过发送。
  static bool get isConfigured =>
      debugConfiguredOverride ?? PlatformQuotaConfig.isConfigured;

  /// 记录一条埋点（同步返回，内部 fire-and-forget）。
  ///
  /// [eventType] 必须是云端 CHECK 白名单值（6 值，见 MEASUREMENT.md §2.1）；
  /// 未配置时跳过发送（首条事件告警一次，进程内去重）；失败仅 debugPrint（不阻断）。
  static void record({
    required String eventType,
    required Map<String, Object?> payload,
    required String sessionTag,
  }) {
    if (!isConfigured) {
      _warnNotConfiguredOnce();
      return;
    }
    unawaited(
      _send(eventType: eventType, payload: payload, sessionTag: sessionTag),
    );
  }

  /// 未配置 ⇒ 唯一可辨识告警（进程内一次）；只报构建期变量名，
  /// **不回显** endpoint/key 实际值（隐私红线）。
  static void _warnNotConfiguredOnce() {
    if (_notConfiguredWarned) return;
    _notConfiguredWarned = true;
    debugPrint(
      '$_kTag 云端埋点未配置：WB_PLATFORM_ENDPOINT / WB_PLATFORM_KEY 为空，'
      '本次及后续埋点已停用；需在带 dart-define 的构建中注入配置。',
    );
  }

  /// 材料指纹（§4-516 续 A 路）：sha256 前 16 位 hex —— **对齐既有实现**
  /// `progressive_diagnosis.dart:997-998`（`crypto.sha256` → `sha.substring(0, 16)`），不造第二种长度。
  /// 不足 200 字符返 null：短文本的指纹可被字典反推，按裁定不发。
  static String? _fp16(String? s) {
    if (s == null || s.length < 200) return null;
    return crypto.sha256.convert(utf8.encode(s)).toString().substring(0, 16);
  }

  /// diagnosed 事件封装（§4-513 续 / §4-516 续）：只传结构化标识与材料指纹，
  /// **不传稿件原文**（`text_fp` 为单向哈希，且 <200 字符时根本不发）。
  ///
  /// 本方法是 diagnosed 载荷的**单一落点**：加键只改这里，不动调用方的行数。
  /// `text_fp` / `text_len` 即按此设计落在这里（第一份稿 §四 已预告）。
  static void recordDiagnosed(
    String sessionId,
    List<String> syndromeIds, {
    String? materialText,
  }) {
    final fp = _fp16(materialText);
    record(
      eventType: 'diagnosed',
      payload: <String, Object?>{
        'syndromes': syndromeIds,
        'syndrome_count': syndromeIds.length,
        if (materialText != null) 'text_len': materialText.length,
        if (fp != null) 'text_fp': fp,
      },
      sessionTag: sessionId,
    );
  }

  static Future<void> _send({
    required String eventType,
    required Map<String, Object?> payload,
    required String sessionTag,
  }) async {
    try {
      final uri = Uri.parse(
        '${debugEndpointOverride ?? PlatformQuotaConfig.endpoint}'
        '$kInteractionEventsPath',
      );
      final headers = <String, String>{
        'x-wb-webapp-access-key':
            debugKeyOverride ?? PlatformQuotaConfig.publishableKey,
        'Content-Type': 'application/json',
        'Prefer': 'return=minimal',
      };
      final aid = anonId;
      final row = buildInteractionEventRow(
        eventType: eventType,
        payload: (aid == null || aid.isEmpty)
            ? payload
            : <String, Object?>{...payload, 'anon_id': aid},
        sessionTag: sessionTag,
      );
      final sender = debugSenderOverride ?? _postViaHttpClient;
      final status = await sender(
        uri,
        headers,
        utf8.encode(jsonEncode(<Map<String, Object?>>[row.toJson()])),
      );
      if (status >= 300) {
        debugPrint('$_kTag $eventType 云端返回 HTTP $status（不阻断）');
      }
    } catch (e) {
      debugPrint('$_kTag $eventType 埋点失败（不阻断）: $e');
    }
  }

  /// 默认实现：dart:io HttpClient 单次 POST（§4-513 探针同形状）。
  static Future<int> _postViaHttpClient(
    Uri uri,
    Map<String, String> headers,
    List<int> body,
  ) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(uri);
      headers.forEach(request.headers.set);
      request.add(body);
      final response = await request.close();
      // 排空响应体：防连接池悬挂。
      await response.transform(utf8.decoder).join();
      return response.statusCode;
    } finally {
      client.close();
    }
  }
}
