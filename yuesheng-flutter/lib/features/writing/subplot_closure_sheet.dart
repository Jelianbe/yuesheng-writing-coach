// ─────────────────────────────────────────────────────────────
// SubplotClosureSheet — 久未回收支线观察清单（T-20261130-03 · A 案）
//
// 只读清单 + 会话内「有意不收」确认：
//   · 数据 100% 复用 subplot_closure_detector（幽灵过滤 / 阈值 / 稳定排序）
//     与 SubplotFactRepository.listSubplots，本文件不复制第二套判据；
//   · 证据诚实：SubplotFacts 无 evidence 列 ⇒ 摘录由引入章正文 findKeywordExcerpt
//     现场反查，查不到就显示「暂未找到记录证据」，不编造、不伪造原文跳转；
//   · 「有意不收」只写内存 Set<String>，不写库、不碰 resolvedChapter，
//     重启即丢失（A 案边界）；已回收行由检测器自行排除，不在本清单出现。
//
// 文案纪律：标题「久未回收的支线（N）」，只观察不判决 —— 不出现
// 「伏笔缺失 / 剧情漏洞 / 必须回收」等判定式措辞。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/app_theme.dart';
import '../../data/database/database.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/subplot_fact_repository.dart';
import '../../providers/app_providers.dart';
import '../../services/chat_context_builder.dart' show findKeywordExcerpt;
import '../../services/subplot_closure_detector.dart';
import 'subplot_closure_row.dart';

/// 久未回收支线清单（底部弹层内容，由 ⋮ 菜单入口打开）。
class SubplotClosureSheet extends ConsumerStatefulWidget {
  final String manuscriptId;

  const SubplotClosureSheet({super.key, required this.manuscriptId});

  @override
  ConsumerState<SubplotClosureSheet> createState() =>
      _SubplotClosureSheetState();
}

class _SubplotClosureSheetState extends ConsumerState<SubplotClosureSheet> {
  bool _loading = true;
  bool _error = false;
  List<SubplotClosureRow> _rows = const [];

  /// 会话内「有意不收」标记（按支线名，作品内 name 唯一）。无任何落库路径。
  final Set<String> _intentionallyUnclosed = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final subplots = await SubplotFactRepository(
        db,
      ).listSubplots(widget.manuscriptId);
      final chapters = await ChapterRepository(
        db,
      ).listChapters(widget.manuscriptId);
      if (!mounted) return;
      setState(() {
        _rows = _buildRows(subplots, chapters);
        _loading = false;
        _error = false;
      });
    } catch (_) {
      // 边界层（仓储读）：失败如实降级为错误态，不吞错、不伪造空清单。
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = true;
      });
    }
  }

  /// 复用检测器产出清单行：输入投影 → 幽灵过滤 → 检测，本方法只做接线。
  List<SubplotClosureRow> _buildRows(
    List<SubplotFact> subplots,
    List<Chapter> chapters,
  ) {
    if (chapters.isEmpty) return const [];
    final existing = chapters.map((c) => c.sortOrder).toSet();
    final inputs = [
      for (final s in subplots)
        (
          name: s.name,
          introducedChapter: s.introducedChapter,
          resolvedChapter: s.resolvedChapter,
          introducedSortOrder: s.introducedChapterSortOrder,
        ),
    ];
    final dropped = dropGhostIntroducedSubplots(inputs, existing);
    final current = chapters
        .map((c) => c.sortOrder)
        .reduce((a, b) => a > b ? a : b);
    final observations = detectUnclosedSubplots(
      dropped,
      currentChapter: current,
    );
    return [
      for (final o in observations)
        SubplotClosureRow(
          name: o.name,
          description: o.description,
          excerpt: _excerptFor(o.name, subplots, chapters),
          intentionallyUnclosed: _intentionallyUnclosed.contains(o.name),
        ),
    ];
  }

  /// 记录证据：按引入章身份反查正文里的支线名摘录；查不到返回 null（诚实缺证）。
  String? _excerptFor(
    String name,
    List<SubplotFact> subplots,
    List<Chapter> chapters,
  ) {
    SubplotFact? fact;
    for (final s in subplots) {
      if (s.name == name) {
        fact = s;
        break;
      }
    }
    final key = fact?.introducedChapterSortOrder ?? fact?.introducedChapter;
    if (key == null) return null;
    for (final c in chapters) {
      if (c.sortOrder == key) return findKeywordExcerpt(c.content, name);
    }
    return null;
  }

  /// 会话内切换「有意不收」——只改内存标记，绝不写库 / 不碰 resolvedChapter。
  void _toggleMark(String name) {
    setState(() {
      if (_intentionallyUnclosed.contains(name)) {
        _intentionallyUnclosed.remove(name);
      } else {
        _intentionallyUnclosed.add(name);
      }
      _rows = [
        for (final r in _rows)
          SubplotClosureRow(
            name: r.name,
            description: r.description,
            excerpt: r.excerpt,
            intentionallyUnclosed: _intentionallyUnclosed.contains(r.name),
          ),
      ];
    });
  }

  Future<void> _viewRecord(SubplotClosureRow row) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(row.name, style: AppTextStyles.titleLg),
        content: Text(
          '${row.description}\n${row.excerpt ?? '暂未找到记录证据'}',
          style: AppTextStyles.body,
        ),
        actions: [
          SizedBox(
            height: 48,
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHandle() {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: AppColors.divider,
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.lg),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error) return _buildNotice('加载支线清单失败，请重试');
    if (_rows.isEmpty) return _buildNotice('暂无久未回收的支线');
    return Flexible(
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: _rows.length,
        itemBuilder: (_, i) => SubplotClosureRowTile(
          row: _rows[i],
          onToggle: () => _toggleMark(_rows[i].name),
          onViewRecord: () => _viewRecord(_rows[i]),
        ),
      ),
    );
  }

  Widget _buildNotice(String text) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Text(text, style: AppTextStyles.body),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.page,
          AppSpacing.sm,
          AppSpacing.page,
          AppSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHandle(),
            const SizedBox(height: AppSpacing.sm),
            Text('久未回收的支线（${_rows.length}）', style: AppTextStyles.titleLg),
            const SizedBox(height: AppSpacing.sm),
            _buildContent(),
          ],
        ),
      ),
    );
  }
}
