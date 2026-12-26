// ─────────────────────────────────────────────────────────────
// DiagnosisDetailSheet — 诊断详情面板（批 1）
// 载体：bottom sheet（可拖到 92%），无页签、单一纵向流。
// 分区顺序：标题 → 顶部说明 → 剧情层（需要留意 → 值得保留 → 风格特征）→ 表达层（症候）→ 建议段（段首含下一步重点）→ discovery 折叠条。
// 无观察数据 ⇒ 剧情层出 D1 占位；advice 与 nextFocus 均为空 ⇒ 建议段整体不渲染。
//
// 视觉层级（2026-12-08 舰长批）：面板标题 → 分区（3px 色条）→ 三档（色点 + 档位色）
// → 条目（左侧档位色条 + 引文弱化）→ 建议段浅底卡片。配色真源见 `config/diagnosis_style.dart`。
// 结构件拆到 `_parts.dart` / `_expr_parts.dart`（R-019 文件级 ≤300 行）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../config/app_theme.dart';
import '../services/payloads/diagnosis_summary_card_payload.dart';
import 'diagnosis_cross_chapter_notice.dart';
import 'diagnosis_detail_sheet_expr_parts.dart';
import 'diagnosis_detail_sheet_parts.dart';
import 'discovery_folded_section.dart';
import 'yue_sheet.dart';

// 常量 / 渲染件对测试与调用方保持原导入面（原属本文件）。
export 'diagnosis_detail_sheet_expr_parts.dart'
    show detailAdviceSection, detailExprSection, evidenceColumn;
export 'diagnosis_detail_sheet_parts.dart';

/// 打开诊断详情面板。[focusTier] 非空时滚动定位到对应三档分组。
Future<void> showDiagnosisDetailSheet(
  BuildContext context, {
  required DiagnosisSummaryCardPayload payload,
  String? focusTier,
}) {
  return showYueModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) =>
        _DiagnosisDetailSheet(payload: payload, focusTier: focusTier),
  );
}

class _DiagnosisDetailSheet extends StatefulWidget {
  final DiagnosisSummaryCardPayload payload;
  final String? focusTier;

  const _DiagnosisDetailSheet({required this.payload, this.focusTier});

  @override
  State<_DiagnosisDetailSheet> createState() => _DiagnosisDetailSheetState();
}

class _DiagnosisDetailSheetState extends State<_DiagnosisDetailSheet> {
  late final Map<String, GlobalKey> _groupKeys = {
    for (final tier in const ['watch', 'keep', 'style'])
      tier: GlobalKey(debugLabel: 'detail-group-$tier'),
  };

  DiagnosisSummaryCardPayload get _payload => widget.payload;

  bool get _hasAdviceOrNextFocus =>
      (_payload.advice ?? '').trim().isNotEmpty ||
      (_payload.nextFocus ?? '').trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    if (widget.focusTier != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToTier(widget.focusTier!);
      });
    }
  }

  void _scrollToTier(String tier) {
    final key = _groupKeys[tier];
    final context = key?.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(context, duration: Duration.zero, alignment: 0.1);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      minChildSize: kDetailMin,
      initialChildSize: kDetailInitial,
      maxChildSize: kDetailMax,
      builder: (context, scrollController) {
        // 2026-12-26：跨章逐条（分母不足 / 无台账 ⇒ null，不留空段）。
        final crossChapter = detailCrossChapterSection(
          context,
          _payload.crossChapter,
        );
        return SingleChildScrollView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.xl,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              detailHeader(context, _payload),
              detailPlotSection(context, _payload, groupKeys: _groupKeys),
              // 2026-12-26：跨章逐条（分母不足 / 无台账 ⇒ null，不留空段）。
              if (crossChapter != null) ...[
                detailDivider(context),
                crossChapter,
              ],
              if (_payload.syndromes.isNotEmpty) ...[
                detailDivider(context),
                detailExprSection(context, _payload),
              ],
              if (_hasAdviceOrNextFocus) ...[
                detailDivider(context),
                detailAdviceSection(context, _payload),
              ],
              if (_payload.discovery != null)
                DiscoveryFoldedSection(section: _payload.discovery),
            ],
          ),
        );
      },
    );
  }
}
