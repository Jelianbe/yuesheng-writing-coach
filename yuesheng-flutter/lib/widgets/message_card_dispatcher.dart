// ─────────────────────────────────────────────────────────────
// MessageCardDispatcher — 消息卡片统一分派（批次5 5.1）
//
// 提取自 message_list.dart（L330-442）与 writing_coach_panel.dart
// （L671-828）两套重复分派逻辑，收敛为单一入口，防两处行为漂移。
//
// 返回 null 表示不命中任何结构化卡片，调用方回退 MessageBubble。
//
// 批 E：移除 `messageType == 'suggestion'` 采纳卡死分支（全仓零生产者，且
// teacher_suggestion 的 natural_language 是反馈不是改写稿，成稿入正文违 R-009）。
// 采纳回写在 TeacherSuggestionCard「开始练习」→ teacher_suggestion.adopted_at。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../data/database/database.dart';
import '../types/display_types.dart';
import 'diagnosis_card.dart';
import 'diagnosis_failed_card.dart';
import 'diagnosis_summary/diagnosis_summary_card.dart';
import 'evaluation_report_panel.dart';
import 'gen_ui_card.dart';
import 'outline_confirmation_card.dart';
import 'partial_agreement_card.dart';
import 'phase_summary_card.dart';
import 'phase_upgrade_card.dart';
import 'reference_change_card.dart';
import 'session_harvest_card.dart';
import 'teacher_suggestion_card.dart';
import 'superseded_card_notice.dart';

/// 按 messageType 分派结构化消息卡片。
///
/// 命中返回卡片 widget（含统一纵向 2px 间距），未命中返回 null。
///
/// 参数：
///   [evaluationReport] 评估报告数据（assistant 消息且命中时渲染报告面板）
///   [onTeachPrinciple] Teacher 建议卡「教我原理」回调（参数 = 症候名）
///   [onDismissEvaluationReport] 关闭评估报告回调
///   [onOpenGrowth] 评估报告「查看成长记录」回调（E1-b②，非空才渲染入口）
///   [onContinueTraining] PhaseSummaryCard「继续训练」回调
///   [onViewProfile] PhaseSummaryCard「查看学员画像」回调
///   [onBackToChat] PhaseSummaryCard「返回对话」回调
///   [onRetry] DiagnosisFailedCard「重试」回调
///   [onContinueChat] DiagnosisFailedCard「继续对话」回调
///   [onPartialAgreementSubmit] PartialAgreementCard「提交反馈/快速选项」回调
///   [onPartialAgreementSkip] PartialAgreementCard「跳过此症候」回调
Widget? dispatchMessageCard({
  required BuildContext context,
  required Message msg,
  required bool isStreamingBubble,
  EvaluationData? evaluationReport,
  ValueChanged<String>? onTeachPrinciple,
  VoidCallback? onDismissEvaluationReport,
  VoidCallback? onOpenGrowth,
  VoidCallback? onContinueTraining,
  VoidCallback? onViewProfile,
  VoidCallback? onBackToChat,
  VoidCallback? onRetry,
  VoidCallback? onContinueChat,
  void Function(String feedback, String? quickOption)? onPartialAgreementSubmit,
  VoidCallback? onPartialAgreementSkip,
}) {
  if (isStreamingBubble) return null;
  final card = _cardForMessageType(
    msg,
    onTeachPrinciple: onTeachPrinciple,
    onPartialAgreementSubmit: onPartialAgreementSubmit,
    onPartialAgreementSkip: onPartialAgreementSkip,
    onContinueTraining: onContinueTraining,
    onViewProfile: onViewProfile,
    onBackToChat: onBackToChat,
    onRetry: onRetry,
    onContinueChat: onContinueChat,
  );
  if (card != null) return _wrapWithVerticalPadding(_wrapSuperseded(msg, card));
  if (msg.role == 'assistant' && evaluationReport != null) {
    return _wrapWithVerticalPadding(
      _buildEvaluationReportPanel(
        evaluationReport,
        onDismissEvaluationReport,
        onOpenGrowth,
      ),
    );
  }
  return null;
}

Widget? _cardForMessageType(
  Message msg, {
  ValueChanged<String>? onTeachPrinciple,
  void Function(String feedback, String? quickOption)? onPartialAgreementSubmit,
  VoidCallback? onPartialAgreementSkip,
  VoidCallback? onContinueTraining,
  VoidCallback? onViewProfile,
  VoidCallback? onBackToChat,
  VoidCallback? onRetry,
  VoidCallback? onContinueChat,
}) {
  return switch (msg.messageType) {
    'diagnosis_summary' => _buildDiagnosisSummaryCard(msg),
    'diagnosis_result' => DiagnosisCard.fromMessageContent(
      msg.content,
      sessionId: msg.sessionId,
      // ADR-C132 批3（anchor_ack）：关联触发该诊断的教练消息。
      messageId: msg.id,
    ),
    'teacher_suggestion' => _buildTeacherSuggestionCard(msg, onTeachPrinciple),
    'outline_confirmation' => OutlineConfirmationCard.fromMessageContent(
      msg.content,
    ),
    'reference_change' => ReferenceChangeCard.fromMessageContent(msg.content),
    'phase_upgrade' => PhaseUpgradeCard.fromMessageContent(msg.content),
    'partial_agreement' => _buildPartialAgreementCard(
      msg,
      onPartialAgreementSubmit,
      onPartialAgreementSkip,
    ),
    'phase_summary' => _buildPhaseSummaryCard(
      msg,
      onContinueTraining,
      onViewProfile,
      onBackToChat,
    ),
    'diagnosis_failed' => _buildDiagnosisFailedCard(
      msg,
      onRetry,
      onContinueChat,
    ),
    'genui' => GenUICard.fromMessageContent(msg.content, messageId: msg.id),
    'session_harvest' => SessionHarvestCard.tryFromMessageContent(
      msg.content,
      key: ValueKey('harvest-${msg.id}'),
    ),
    _ => null,
  };
}

Widget _wrapWithVerticalPadding(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
  child: child,
);

/// 批 C：旧诊断卡顶部加一条「已被后面的重跑取代」提示（新卡不显示、不占位）。
///
/// 只认两张真实生产者卡：`diagnosis_summary`（id = payload.diagnosisId）与
/// `teacher_suggestion`（id = payload.suggestionId）。解析失败 / 缺 id ⇒ 原样返回。
Widget _wrapSuperseded(Message msg, Widget card) {
  final type = msg.messageType;
  if (type != 'diagnosis_summary' && type != 'teacher_suggestion') return card;
  String? id;
  try {
    final j = jsonDecode(msg.content) as Map<String, dynamic>;
    final raw = type == 'diagnosis_summary'
        ? j['diagnosisId']
        : j['suggestionId'];
    if (raw is String && raw.isNotEmpty) id = raw;
  } catch (_) {
    return card;
  }
  if (id == null) return card;
  final kind = type == 'diagnosis_summary' ? 'diagnosis' : 'suggestion';
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SupersededCardNotice(kind: kind, id: id),
      card,
    ],
  );
}

Widget _buildTeacherSuggestionCard(
  Message msg,
  ValueChanged<String>? onTeachPrinciple,
) => TeacherSuggestionCard.fromMessageContent(
  msg.content,
  onTeachPrinciple: onTeachPrinciple,
);

Widget? _buildDiagnosisSummaryCard(Message msg) =>
    DiagnosisSummaryCard.fromMessageContent(
      msg.content,
      sessionId: msg.sessionId,
      messageId: msg.id,
    );

Widget _buildPartialAgreementCard(
  Message msg,
  void Function(String feedback, String? quickOption)? onSubmit,
  VoidCallback? onSkip,
) => PartialAgreementCard.fromMessageContent(
  msg.content,
  onSubmit: onSubmit,
  onSkip: onSkip,
);

Widget _buildPhaseSummaryCard(
  Message msg,
  VoidCallback? onContinueTraining,
  VoidCallback? onViewProfile,
  VoidCallback? onBackToChat,
) => PhaseSummaryCard.fromMessageContent(
  msg.content,
  onContinueTraining: onContinueTraining,
  onViewProfile: onViewProfile,
  onBackToChat: onBackToChat,
);

Widget _buildDiagnosisFailedCard(
  Message msg,
  VoidCallback? onRetry,
  VoidCallback? onContinueChat,
) => DiagnosisFailedCard.fromMessageContent(
  msg.content,
  onRetry: onRetry,
  onContinueChat: onContinueChat,
);

Widget _buildEvaluationReportPanel(
  EvaluationData evaluation,
  VoidCallback? onDismiss,
  VoidCallback? onOpenGrowth,
) => EvaluationReportPanel(
  evaluation: evaluation,
  onDismiss: onDismiss,
  onOpenGrowth: onOpenGrowth,
);
