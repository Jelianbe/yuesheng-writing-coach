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

class ChapterRecapStrip extends ConsumerStatefulWidget {
  const ChapterRecapStrip({super.key, required this.chapterId});

  /// 当前章节 id（读的是它的**上一章**摘要）。
  final String chapterId;

  @override
  ConsumerState<ChapterRecapStrip> createState() => _ChapterRecapStripState();
}

class _ChapterRecapStripState extends ConsumerState<ChapterRecapStrip> {
  bool _invalidatedOnce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ★ 挂载即作废旧结果（T-20261220-04 舰长裁 A.3）。
    // 现在的形态是「关面板 ⇒ provider autoDispose ⇒ 重开重算」，本来就刷新；
    // 这一句是给**将来把面板改成常驻**留的保险：那种形态下 provider 不会被
    // dispose，没有这句就会退回「改完前章仍显绿态」的永久缓存缺陷（真机实测过）。
    // 幂等：invalidate 只标记失效，若本就没有缓存则等价空操作。
    // 位置说明：不能在 initState 里调（届时 InheritedWidget 依赖尚未建立，
    // 实测抛 `dependOnInheritedWidgetOfExactType ... before initState() completed`）；
    // didChangeDependencies 首次回调即「依赖已就绪且尚未 build」，是唯一合法点。
    if (_invalidatedOnce) return;
    _invalidatedOnce = true;
    ref.invalidate(previousChapterRecapProvider(widget.chapterId));
  }

  @override
  Widget build(BuildContext context) {
    final view = ref
        .watch(previousChapterRecapProvider(widget.chapterId))
        .valueOrNull;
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
