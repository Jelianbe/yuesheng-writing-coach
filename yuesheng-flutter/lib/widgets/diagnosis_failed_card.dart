// ─────────────────────────────────────────────────────────────
// DiagnosisFailedCard — 诊断失败卡片（缺口清单 B 类：消息卡片类型）
// 真源：yuesheng-android/src/components/chat/message-cards/DiagnosisFailedCard.tsx
//
// 展示型卡片：诊断未检出明显问题时触发——
//   1. 搜索图标圆底 + 「未检测到明显问题」
//   2. 建议列表（默认 3 条 / 可外部注入）
//   3. 双按钮：重试 / 继续对话
//   4. failureCount ≥ 阈值时显示多次失败提示
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/shared_constants.dart';
import '../services/message_card_service.dart';
import '../theme/app_typography.dart';

/// 默认诊断失败建议列表（对齐 RN DEFAULT_DIAGNOSIS_SUGGESTIONS）
const List<String> defaultDiagnosisSuggestions = [
  '上传一段你最近写的文章',
  '描述你写作时卡住的场景',
  '具体说说遇到的问题',
];

class DiagnosisFailedCard extends StatelessWidget {
  final int failureCount;

  /// 失败原因码（`kDiagnosisFailureReasons` 之一；卡 B 引入）。
  ///
  /// `null` = 本字段引入前落库的历史行 / 未注入 ⇒ 走 legacy 文案（原样输出旧串）。
  final String? reason;

  /// 是否在标题里拼出机器码（debug 形态）。默认 = [kDebugMode]。
  ///
  /// 显式入参只为让 AC5 能在同进程内断言 debug / release 两形态
  /// （`flutter test` 下 [kDebugMode] 恒真，无法切换）。
  final bool debugShowReasonCode;

  /// 建议列表，不传则使用默认建议
  final List<String> suggestions;

  /// 重试回调：以原文重发本轮失败消息（对齐 RN onAddContent 语义）
  final VoidCallback? onRetry;

  /// 继续对话回调（对齐 RN onContinueChat）
  final VoidCallback? onContinueChat;

  const DiagnosisFailedCard({
    super.key,
    required this.failureCount,
    this.reason,
    this.debugShowReasonCode = kDebugMode,
    this.suggestions = const [],
    this.onRetry,
    this.onContinueChat,
  });

  /// 便利构造：从 Message.content 的 JSON 解析 payload 渲染
  /// 由 MessageList message_type='diagnosis_failed' 分支直接调用
  static DiagnosisFailedCard fromMessageContent(
    String content, {
    Key? key,
    VoidCallback? onRetry,
    VoidCallback? onContinueChat,
  }) {
    try {
      final payload = DiagnosisFailedCardPayload.fromJson(
        jsonDecode(content) as Map<String, dynamic>,
      );
      return DiagnosisFailedCard(
        key: key,
        failureCount: payload.failureCount,
        reason: payload.reason,
        onRetry: onRetry,
        onContinueChat: onContinueChat,
      );
    } catch (_) {
      return DiagnosisFailedCard(
        key: key,
        failureCount: 0,
        onRetry: onRetry,
        onContinueChat: onContinueChat,
      );
    }
  }

  /// 展示建议：外部注入优先 → 按 reason 分型 → legacy 默认三条。
  ///
  /// legacy 三条全是「你补内容」，在失败场景下是错误归因；但它被
  /// `diagnosis_failed_card_test.dart:35-37` 钉住 ⇒ 只在 reason 为 null 时使用。
  List<String> get _displaySuggestions {
    if (suggestions.isNotEmpty) return suggestions;
    return _suggestionsByReason[reason] ?? defaultDiagnosisSuggestions;
  }

  static const Map<String, List<String>> _suggestionsByReason = {
    'llm_call_failed': ['到设置页检查 API 配置', '确认网络可用后重试'],
    'parse_failed': ['再试一次（同一段即可，不必改内容）', '若连续出现，把这轮篇幅缩短后再试'],
    'timeout': ['网络不稳时稍后再试', '缩短本轮诊断的章节篇幅'],
    'storage_failed': ['重试保存', '若反复出现，先到设置页备份数据'],
    // T-20261225（关4 真机分型表：b2/b3 = sse_bad_json，e1/e2 = empty_stream）：
    // 两码原先没有条目 ⇒ 掉进 legacy 三条「上传一段你最近写的文章」，而用户明明
    // 已经给了正文 ⇒ 错误归因，与本文件 96 行的设计意图相反。
    'empty_stream': ['原样再试一次（这段不用改）', '连续出现就换个网络，或把本章篇幅缩短再试'],
    'sse_bad_json': ['原样再试一次（这段不用改）', '连续出现多半是网络或代理把返回改坏了，换个网络再试'],
    'unknown': ['再试一次', '换个说法描述你遇到的问题'],
  };

  @override
  Widget build(BuildContext context) {
    final showHint = failureCount >= UILimits.failureWarningThreshold;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          decoration: BoxDecoration(
            color: context.palette.surfaceWhite,
            border: Border.fromBorderSide(
              BorderSide(color: context.palette.border),
            ),
          ),
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              _buildIcon(context),
              const SizedBox(height: AppSpacing.md),
              ..._buildTitleBlock(context),
              const SizedBox(height: AppSpacing.md),
              _buildSuggestions(context),
              const SizedBox(height: AppSpacing.md),
              _buildButtonRow(context),
              if (showHint) ..._buildHint(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIcon(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: context.palette.surface,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.search, size: 28, color: context.palette.textTertiary),
    );
  }

  /// 标题与说明：按 reason 分支；`null` 与 `empty_match` 走 legacy（原样输出旧文案）。
  ///
  /// ★ legacy 分支的文案**不是**新造表达：`empty_match` 是成功语义（零症候），
  ///   按 R-027 §2.1 本就不在失败卡使用；万一历史行带该码，也必须原样显示旧串（AC2）。
  /// ★ debug 拼码只在**有真实原因码**时启用：legacy 分支必须逐字保持旧串，
  ///   否则 `find.text('未检测到明显问题')` 在 debug 态（测试态 `kDebugMode` 恒真）
  ///   会整体失配 ⇒ 八处既有断言零改动不成立（实测：不加这道闸时 3 红）。
  List<Widget> _buildTitleBlock(BuildContext context) {
    final isLegacy = reason == null || reason == 'empty_match';
    final title = switch (reason) {
      null || 'empty_match' => '未检测到明显问题',
      'llm_call_failed' => '模型调用失败',
      'parse_failed' => '诊断解析失败',
      'timeout' => '请求超时',
      'storage_failed' => '数据保存失败',
      _ => '诊断没能完成',
    };
    final detail = switch (reason) {
      null || 'empty_match' => '你可以尝试补充更多写作内容或具体描述遇到的问题。',
      'llm_call_failed' => '这次没拿到模型回复，通常是网络或 API 配置的问题。',
      'parse_failed' => '模型有回复，但诊断内容没按格式给出，所以没能出结果。',
      'timeout' => '等了太久，没收到模型的完整回复。',
      'storage_failed' => '诊断已经出来了，但没能存到本机，所以看不到结果。',
      _ => '这次没拿到可读的诊断结论，可以重试一次。',
    };
    return [
      Text(
        debugShowReasonCode && !isLegacy ? '$title（$reason）' : title,
        textAlign: TextAlign.center,
        style: context.text.title,
      ),
      const SizedBox(height: 6),
      Text(
        detail,
        textAlign: TextAlign.center,
        style: context.text.body.copyWith(height: 1.4),
      ),
    ];
  }

  List<Widget> _buildHint(BuildContext context) {
    return [
      const SizedBox(height: 8),
      Text(
        '提示：多次诊断失败后建议主动描述问题',
        textAlign: TextAlign.center,
        style: context.text.caption.copyWith(
          color: context.palette.disabledText,
        ),
      ),
    ];
  }

  /// 建议列表（对齐 RN suggestionsSection）
  Widget _buildSuggestions(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '建议：',
            style: context.text.subBody.copyWith(fontWeight: FontWeight.w600),
          ),
          for (final suggestion in _displaySuggestions)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '•',
                    style: context.text.subBody.copyWith(
                      fontWeight: FontWeight.w600,
                      color: context.palette.primary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      suggestion,
                      style: context.text.subBody.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 按钮行：重试（primary）| 继续对话（描边）
  Widget _buildButtonRow(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: onRetry ?? () {},
              style: FilledButton.styleFrom(
                backgroundColor: context.palette.primary,
                padding: EdgeInsets.zero,
                textStyle: context.text.body.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('重试'),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 48,
            child: OutlinedButton(
              onPressed: onContinueChat ?? () {},
              style: OutlinedButton.styleFrom(
                foregroundColor: context.palette.textTertiary,
                side: BorderSide(color: context.palette.border),
                padding: EdgeInsets.zero,
                textStyle: context.text.body.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('继续对话'),
            ),
          ),
        ),
      ],
    );
  }
}
