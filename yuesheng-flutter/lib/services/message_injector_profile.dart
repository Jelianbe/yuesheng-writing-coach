// ─────────────────────────────────────────────────────────────
// message_injector_profile — 画像与教学计划延续支（C1-5 第 1 批下沉）
//
// 从 message_injector.dart 逐字位移：学员画像注入、上一轮教学计划延续注入，
// 以及随画像计算的认知风格注文槽位（尾部提示段读取）。本批只改文件边界：
// 不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/student_profile.dart';
import 'package:writingcoach/services/student_profile_format.dart';

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// 画像与教学计划延续持有者：接收编排器注入的仓储，承载画像段与教学计划
/// 延续段。MessageInjector 公开方法直接委托到本类，不另起转发壳。
class ProfileInjectionSupport {
  final SessionRepository _sessionRepo;
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;

  /// A-1c：认知风格注文（无 onboarding 时随画像计算，历史之后追加）。
  /// 画像段写入、尾部提示段读取；属消息级动态项，不留在稳定注入段。
  String? cognitiveStyleNote;

  ProfileInjectionSupport({
    required SessionRepository sessionRepo,
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
  }) : _sessionRepo = sessionRepo,
       _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo;

  /// 5.0：学员画像注入（跨会话上下文）
  Future<void> injectStudentProfile({
    required String sessionId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // A-1c：认知风格段随消息关键词计数变化（消息级动态项），
    // 从稳定注入段移除，改由 injectTrailingHints 在历史之后追加。
    cognitiveStyleNote = null;
    try {
      final profileResult = await buildStudentContext(
        diagnosisRepo: _diagnosisRepo,
        studentModelRepo: _studentModelRepo,
        sessionRepo: _sessionRepo,
        sessionId: sessionId,
        includeCognitiveStyle: false,
      );
      cognitiveStyleNote = buildCognitiveStyleNote(
        profileResult.profile,
        hasOnboarding: profileResult.hasOnboarding,
      );
      if (profileResult.text.isNotEmpty) {
        markStage(BudgetStageNames.studentProfile);
        messages.add(ChatMessage(role: 'system', content: profileResult.text));
      }
    } catch (e, st) {
      _logSafeRun('画像注入失败不阻断主流程', e, st);
    }
  }

  /// 5.0.0b：注入上一轮教学焦点的 focus_reason + nextFocus
  Future<void> injectPreviousTeachingPlan({
    required String sessionId,
    required List<ChatMessage> messages,
  }) async {
    try {
      final latestDiag = await _diagnosisRepo.getLatestDiagnosis(sessionId);
      if (latestDiag == null) return;
      final parts = <String>[];
      if (latestDiag.focusReason != null &&
          latestDiag.focusReason!.isNotEmpty) {
        parts.add('**上一轮教学焦点理由**：${latestDiag.focusReason}');
      }
      if (latestDiag.nextFocus != null && latestDiag.nextFocus!.isNotEmpty) {
        parts.add('**上轮设定的下一步方向**：${latestDiag.nextFocus}');
      }
      if (parts.isEmpty) return;
      messages.add(
        ChatMessage(
          role: 'system',
          content:
              '# 上一轮教学计划延续（系统注入）\n\n'
              '${parts.join('\n\n')}\n\n'
              '请保持教学连贯性，延续上轮设定的方向。',
        ),
      );
    } catch (e, st) {
      _logSafeRun('教学计划延续注入失败不阻断主流程', e, st);
    }
  }
}
