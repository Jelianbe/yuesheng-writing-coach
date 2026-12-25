// ─────────────────────────────────────────────────────────────
// chat_attitude_controller — 聊天页态度档位/建议动作控制器
//
// 从 chat_attitude.dart（原 part/extension）真分解而来：
//   handleAttitudeChange / checkAttitudeSuggestion
//   / handleAcceptAttitudeSuggestion / handleDismissAttitudeSuggestion
//   / scheduleAttitudeCheck / loadAttitude
//
// 依赖经 [ChatPageHost] 显式注入；P2 阶段活跃问题加载委托
// [ChatDiagnosisController]。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/database.dart';
import '../../data/repositories/session_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/session_providers.dart';
import '../../services/decode_guard.dart';
import '../../services/attitude_advisor.dart';
import '../../types/teaching_types.dart';
import 'chat_diagnosis_controller.dart';
import 'chat_page_host.dart';
import '../../config/svc_copy.dart';

/// 是否诊断呈现类消息：旧 `diagnosis_result` 存量 + 新 `diagnosis_summary`。
bool isDiagnosisMessageType(String? type) =>
    type == 'diagnosis_result' || type == 'diagnosis_summary';

/// 聊天页态度档位与建议动作
class ChatAttitudeController {
  final ChatPageHost host;
  final ChatDiagnosisController diagnosis;

  ChatAttitudeController(this.host, this.diagnosis);

  /// 切换态度：乐观更新 → persistAttitude 双写 → 失败回滚（对齐 RN setAttitude）
  Future<void> handleAttitudeChange(AttitudeLevel attitude) async {
    if (attitude == host.attitude) return;
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;

    final prev = host.attitude;
    final wasLocked = host.isAttitudeLocked;
    host.setAttitude(attitude);
    try {
      await host.ref
          .read(chatServiceProvider)
          .persistAttitude(bootstrap.sessionId, attitude);
      // C129（断点 B）：persistAttitude 成功 = 本会话即时锁定自身态度，
      // 设置页改全局教练不再影响本会话（同步 UI 锁定徽标）。
      host.setAttitudeLocked(true);
    } catch (e) {
      host.setAttitude(prev);
      host.setAttitudeLocked(wasLocked);
      if (host.context.mounted) {
        ScaffoldMessenger.of(
          host.context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('态度切换'))));
      }
    }
  }

  /// 批次 12 态度建议：检查是否需要建议切换档位（对齐 RN checkAttitudeSuggestion）。
  ///
  /// 从消息中提取最新 diagnosis_result 的症候严重度列表作为诊断输入，
  /// 命中阈值且未在冷却期内则展示建议并记录建议时间。
  Future<void> checkAttitudeSuggestion() async {
    // 本检查由 scheduleAttitudeCheck 的 500ms 延迟回调触发；页面在此期间被
    // 销毁（切会话/返回/真机 E2E teardown）时 ref 已不可用，此处必须先挡，
    // 否则抛 "Cannot use ref after the widget was disposed"（实测真机 E2E ①）。
    if (!host.mounted) return;
    if (host.attitudeSuggestion != null) return; // 已有建议则跳过（对齐 RN）
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;

    final sessionRepo = SessionRepository(host.ref.read(appDatabaseProvider));
    final messages = await sessionRepo.listMessages(bootstrap.sessionId);
    if (!host.mounted) return; // await 期间被销毁 → 后续 setState 同样要挡
    final syndromes = extractSeverities(messages);

    // B4：接入连续负反馈降档信号（否则降档逻辑为死代码）
    final consecutiveNegative = computeAttitudeDowngradeSignal(
      messages.map((m) => (role: m.role, content: m.content)).toList(),
    );

    final suggestion = suggestAttitudeAdjustment(
      currentAttitude: host.attitude,
      currentPhase: host.phase,
      syndromes: syndromes,
      messageCount: messages.length,
      consecutiveNegativeFeedback: consecutiveNegative,
      lastSuggestionTime: host.lastSuggestionTime,
    );
    if (suggestion != null && host.mounted) {
      host.setAttitudeSuggestion(
        suggestion,
        lastSuggestionTime: DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  /// 最新诊断消息 → 症候严重度列表（无诊断 = 空列表）。
  @visibleForTesting
  static List<Severity> extractSeverities(List<Message> messages) {
    final lastDiagnosis = messages
        .where((m) => isDiagnosisMessageType(m.messageType))
        .lastOrNull;
    final syndromes = <Severity>[];
    if (lastDiagnosis == null) return syndromes;
    try {
      final payload = jsonDecode(lastDiagnosis.content) as Map<String, dynamic>;
      final rawList = (payload['syndromes'] as List?) ?? const [];
      for (final raw in rawList) {
        final sev = Severity.fromString((raw as Map)['severity'] as String?);
        if (sev != null) syndromes.add(sev);
      }
    } catch (e) {
      // 解析失败按无诊断处理（降级不变）。B24 定性（2026-09-20）：**有意成立、
      // 静默违反 R-028** ⇒ 补留痕；否则「建议横幅再不出现」无从区分
      // 「无诊断 / 冷却期 / 脏数据」三种成因。
      logDecodeFailure(field: 'attitudeDiagnosisPayload', error: e);
    }
    return syndromes;
  }

  /// 批次 12 态度建议：接受 → 切换到目标档位 + 关闭横幅。
  Future<void> handleAcceptAttitudeSuggestion() async {
    final suggestion = host.attitudeSuggestion;
    if (suggestion == null) return;
    host.setAttitudeSuggestion(null);
    await handleAttitudeChange(suggestion.targetLevel);
  }

  /// 批次 12 态度建议：暂不 → 关闭横幅（对齐 RN dismissAttitudeSuggestion）
  void handleDismissAttitudeSuggestion() {
    if (!host.mounted) return;
    host.setAttitudeSuggestion(null);
  }

  /// 批次 12 态度建议：延迟检查（对齐 RN setTimeout(CHAT_DELAYS.ATTITUDE_CHECK_MS)）
  void scheduleAttitudeCheck() {
    Future.delayed(const Duration(milliseconds: 500), checkAttitudeSuggestion);
  }

  /// 加载已持久化的态度 + 阶段（bootstrap 完成后调用）。
  Future<void> loadAttitude(String sessionId) async {
    try {
      final state = await host.ref
          .read(chatServiceProvider)
          .loadAttitudeState(sessionId);
      if (!host.mounted) return;
      // 会话级态度优先（锁定）；无持久态度时 loadAttitudeState 已回退全局激活人格
      // （activePersonaName 供菜单体现「当前教练」；isAttitudeLocked 驱动「本会话已锁定」徽标）
      host.applyAttitudeState(
        state.attitude,
        state.phase,
        activePersonaName: state.activePersonaName,
        isAttitudeLocked: state.isAttitudeLocked,
      );
      // 批次 18：P2 阶段进入时加载活跃问题（对齐 RN useEffect currentPhase 依赖）
      if (state.phase == TeachingPhase.p2PracticeLoop) {
        unawaited(diagnosis.loadActiveProblems(sessionId));
      }
    } catch (e, st) {
      // 加载失败保持默认档位——「release 不向用户暴露技术细节」**成立**（不加
      // SnackBar）；但 B24 定性：日志侧同样零痕迹违反 R-028 ⇒ 只补留痕。
      logSilentDegrade(operation: 'loadAttitudeState', error: e, stack: st);
    }
  }
}
