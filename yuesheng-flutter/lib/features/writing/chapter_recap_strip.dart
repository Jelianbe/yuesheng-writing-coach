// ─────────────────────────────────────────────────────────────
// chapter_recap_strip — 写作页「上一章摘要」只读条（T-20261220-03）
//
// 形态：教练面板顶部一行折叠区，展示**上一章**摘要；正文改过而摘要未重算时
// 走灰态（「正文已改，摘要待更新」）。
//
// ★ 只读：本 widget 无任何写入口（摘要写路径在诊断 runner）。
// ★ 不进 prompt：这里是展示层，摘要文本不回流诊断链路（见两条禁令常量
//   `kRecapNotEvidence` / `kRecapNeverPromptInjected`）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_palette.dart';
import '../../providers/recap_providers.dart';
import '../../services/chapter_recap_wiring.dart';

class ChapterRecapStrip extends ConsumerWidget {
  const ChapterRecapStrip({super.key, required this.chapterId});

  /// 当前章节 id（读的是它的**上一章**摘要）。
  final String chapterId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(previousChapterRecapProvider(chapterId)).valueOrNull;
    if (view == null || view.isBlank) return const SizedBox.shrink();
    return _RecapCard(view: view);
  }
}

class _RecapCard extends StatelessWidget {
  const _RecapCard({required this.view});

  final ChapterRecapView view;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stale = view.isStale;
    final bodyColor = stale ? palette.disabledText : palette.textSecondary;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: stale ? palette.paper : palette.primarySoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.borderSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _titleRow(palette, stale),
          const SizedBox(height: 4),
          Text(
            view.text,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, height: 1.35, color: bodyColor),
          ),
        ],
      ),
    );
  }

  Widget _titleRow(AppPalette palette, bool stale) {
    final color = stale ? palette.disabledText : palette.textSecondary;
    return Row(
      children: [
        Icon(Icons.article_outlined, size: 13, color: color),
        const SizedBox(width: 4),
        Text(
          '上一章摘要',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
        if (stale) ...[
          const SizedBox(width: 8),
          // 灰态：正文已改、摘要未重算
          Text(
            '正文已改，摘要待更新',
            style: TextStyle(fontSize: 11, color: palette.disabledText),
          ),
        ],
      ],
    );
  }
}
