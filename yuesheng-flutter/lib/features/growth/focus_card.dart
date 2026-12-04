// ─────────────────────────────────────────────────────────────
// focus_card — 教学线 P1-4「当前焦点 + 下一步」卡
//
// 一卡三段（竖屏克制）：停滞条（可选）→ 当前焦点 → 下一步建议。
// 展示 + 单点跳转：点卡体进该症候的资料详情（T-20261204-07 a 案，
// 零新增文案，只接通路；a 案不触 R-027）。
// 数据由 buildFocusCardData 组装（services 层），本文件只渲染。
// R-009：全部文案为系统建议，不强制。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../services/focus_card_builder.dart';
import '../../services/syndrome_learner_notes.dart';

/// 当前焦点卡。data == null 时调用方不应渲染本组件。
class FocusCard extends StatelessWidget {
  final FocusCardData data;

  const FocusCard({super.key, required this.data});

  /// 点卡进资料详情。症候 ID 不在资料注册表内 ⇒ 静默降级：
  /// 不崩、不跳空页（T-20261204-07 §五）。
  void _openFocusDetail(BuildContext context) {
    final note = syndromeLearnerNoteById(data.focusId);
    if (note == null) return;
    context.push('/syndrome-learner-detail/${note.id}', extra: note);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.stagnated) _StagnationBanner(reason: data.stagnationReason),
        _Card(
          onTap: () => _openFocusDetail(context),
          child: _CardBody(data: data),
        ),
      ],
    );
  }
}

/// 卡体（焦点 + 为什么 + 下一步，R-019 拆出）。
class _CardBody extends StatelessWidget {
  final FocusCardData data;

  const _CardBody({required this.data});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前焦点',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '建议先关注：${data.focusName}',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            data.progressNarrative,
            style: TextStyle(fontSize: 12, color: context.palette.primary),
          ),
          const SizedBox(height: 6),
          Text(
            data.reason,
            style: TextStyle(
              fontSize: 12,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '下一步：可练「${data.focusName}」的 ${data.skillLevel.value} '
            '${data.skillLevel.label} · ${data.intervention.value}'
            '（${data.intervention.label}）',
            style: TextStyle(fontSize: 13, color: context.palette.primary),
          ),
        ],
      ),
    );
  }
}

/// 停滞提示条（仅当 detectStagnation 命中）。
class _StagnationBanner extends StatelessWidget {
  final String? reason;

  const _StagnationBanner({this.reason});

  @override
  Widget build(BuildContext context) {
    final text = reason == null || reason!.isEmpty
        ? '最近多次诊断未见改善信号，建议调整练习方式'
        : '最近多次诊断未见改善信号（$reason），建议调整练习方式';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.palette.warningBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: context.palette.warning),
      ),
    );
  }
}

/// 通用卡片（左侧 4dp 竹青色条，与成长页 _Card 视觉一致）。
///
/// 底色由 `Material` 承载（不再用 `Container(color:)`）：卡片一旦可点，
/// 水波纹必须画在底色**之上**，而 `Container` 的不透明底色会把水波纹盖掉
/// ⇒ 成了「有 InkWell 但点了没反馈」。与先例
/// `diagnostic_reference_page.dart:62-66` 同构（`Material(color:) → InkWell`），
/// 画面逐像素不变（同一 surface 色、同一 ClipRRect 圆角）。
class _Card extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _Card({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Material(
        color: context.palette.surface,
        child: InkWell(onTap: onTap, child: child),
      ),
    );
  }
}
