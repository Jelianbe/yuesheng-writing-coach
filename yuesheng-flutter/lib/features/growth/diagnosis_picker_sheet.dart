// ─────────────────────────────────────────────────────────────
// DiagnosisPickerSheet — 诊断章节选择弹层（缺口清单第 7 项）
// 真源：yuesheng-android/src/components/diagnosis/DiagnosisPickerModal.tsx
//
// 成长页「写作诊断」入口：作品列表 → 展开章节 → 点击选章。
// 章节内容 <100 字时提示先编辑；空库引导去书架创建。
// 选择后由调用方跳转对话页触发自动诊断（startDiagnosis 语义）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_theme.dart';
import '../../config/shared_constants.dart';
import '../../data/database/database.dart';
import '../../data/repositories/chapter_repository.dart';
import '../../data/repositories/manuscript_repository.dart';
import '../../providers/app_providers.dart';
import '../../config/app_routes.dart';
import '../../theme/app_typography.dart';
import '../../config/app_palette.dart';

/// 章节选择回调（manuscriptId + 章节）
typedef DiagnosisChapterCallback =
    void Function(String manuscriptId, Chapter chapter);

class DiagnosisPickerSheet extends ConsumerStatefulWidget {
  final DiagnosisChapterCallback onSelect;

  /// 只列这一本书的章节并自动展开（2026-12-27：导入成功弹层「换一章诊断」
  /// 复用本弹层，用户刚导入一本书，没必要让他先从全库作品里再挑一次）。
  final String? onlyManuscriptId;

  const DiagnosisPickerSheet({
    super.key,
    required this.onSelect,
    this.onlyManuscriptId,
  });

  @override
  ConsumerState<DiagnosisPickerSheet> createState() =>
      _DiagnosisPickerSheetState();
}

class _DiagnosisPickerSheetState extends ConsumerState<DiagnosisPickerSheet> {
  List<Manuscript> _manuscripts = [];
  String? _expandedMsId;
  Map<String, List<Chapter>> _chaptersMap = {};
  Map<String, int> _visibleCountMap = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = ref.read(appDatabaseProvider);
      final only = widget.onlyManuscriptId;
      final list = only == null
          ? await ManuscriptRepository(db).listManuscripts()
          : (await ManuscriptRepository(
              db,
            ).listManuscripts()).where((m) => m.id == only).toList();
      if (!mounted) return;
      setState(() {
        _manuscripts = list;
        _loading = false;
        // 单书模式直接展开该书章节，省一次点击。
        if (only != null && list.length == 1) _expandedMsId = only;
      });
      if (only != null && list.length == 1) await _toggleExpandLoaded(only);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 已确定展开目标时加载章节（不触发 `_toggleExpand` 的收起语义）。
  Future<void> _toggleExpandLoaded(String manuscriptId) async {
    if (_chaptersMap.containsKey(manuscriptId)) return;
    final db = ref.read(appDatabaseProvider);
    final chapters = await ChapterRepository(db).listChapters(manuscriptId);
    if (!mounted) return;
    setState(() {
      _chaptersMap = {..._chaptersMap, manuscriptId: chapters};
      _visibleCountMap = {
        ..._visibleCountMap,
        manuscriptId: UILimits.chapterListInitial,
      };
    });
  }

  Future<void> _toggleExpand(String manuscriptId) async {
    if (_expandedMsId == manuscriptId) {
      setState(() => _expandedMsId = null);
      return;
    }
    setState(() => _expandedMsId = manuscriptId);
    if (!_chaptersMap.containsKey(manuscriptId)) {
      final db = ref.read(appDatabaseProvider);
      final chapters = await ChapterRepository(db).listChapters(manuscriptId);
      if (!mounted) return;
      setState(() {
        _chaptersMap = {..._chaptersMap, manuscriptId: chapters};
        _visibleCountMap = {
          ..._visibleCountMap,
          manuscriptId: UILimits.chapterListInitial,
        };
      });
    }
  }

  void _loadMore(String manuscriptId) {
    setState(() {
      _visibleCountMap = {
        ..._visibleCountMap,
        manuscriptId:
            (_visibleCountMap[manuscriptId] ?? UILimits.chapterListInitial) +
            UILimits.chapterListLoadMore,
      };
    });
  }

  void _handleSelect(String manuscriptId, Chapter chapter) {
    Navigator.of(context).pop();
    // 对齐 RN：内容过短先提示，不发诊断
    if (chapter.content.trim().length < UILimits.diagnosisWordThreshold) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('章节内容少于 ${UILimits.diagnosisWordThreshold} 字，请先编辑章节'),
        ),
      );
      return;
    }
    widget.onSelect(manuscriptId, chapter);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.only(bottom: AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHandle(context),
            ..._buildHeaderText(context),
            const SizedBox(height: 12),
            _buildPickerList(context),
            const SizedBox(height: 8),
            _buildCancelButton(context),
          ],
        ),
      ),
    );
  }

  /// 顶部拖拽把手
  Widget _buildHandle(BuildContext context) {
    return Container(
      width: 40,
      height: 4,
      margin: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.md),
      decoration: BoxDecoration(
        color: context.palette.border,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
    );
  }

  /// 标题 + 副标题
  List<Widget> _buildHeaderText(BuildContext context) {
    return [
      Text(
        '选择要诊断的章节',
        textAlign: TextAlign.center,
        style: context.text.titleLg,
      ),
      const SizedBox(height: 4),
      Text(
        '选择一个章节进行写作分析',
        textAlign: TextAlign.center,
        style: context.text.subBody,
      ),
    ];
  }

  /// 列表区：加载中 / 空库 / 作品列表
  Widget _buildPickerList(BuildContext context) {
    return Flexible(
      child: _loading
          ? SizedBox(
              height: 120,
              child: Center(
                child: CircularProgressIndicator(
                  color: context.palette.primary,
                ),
              ),
            )
          : _manuscripts.isEmpty
          ? _buildEmpty()
          : _buildList(),
    );
  }

  /// 取消按钮
  Widget _buildCancelButton(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: OutlinedButton(
        onPressed: () => Navigator.of(context).pop(),
        style: OutlinedButton.styleFrom(
          foregroundColor: context.palette.textSecondary,
          side: BorderSide(color: context.palette.border),
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
        child: const Text('取消', style: TextStyle(fontWeight: FontWeight.w500)),
      ),
    );
  }

  /// 空库：引导去书架创建
  Widget _buildEmpty() {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '还没有作品',
            style: TextStyle(fontSize: 14, color: context.palette.textTertiary),
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: () {
              // 先关弹层再导航：pop 同步入队，go 走 go_router 路由栈，
              // 两栈互不干扰；若顺序颠倒（先 go）会带着 sheet 一起消失。
              Navigator.of(context).pop();
              context.go(AppRoutes.bookshelf);
            },
            child: Text(
              '去书架创建 →',
              style: TextStyle(fontSize: 14, color: context.palette.primary),
            ),
          ),
        ],
      ),
    );
  }

  /// 作品 → 章节列表（列表区高度对齐 RN PICKER_LAYOUT.listMaxHeight=400）
  Widget _buildList() {
    return SizedBox(
      height: 400,
      child: ListView.builder(
        itemCount: _manuscripts.length,
        itemBuilder: (context, index) {
          final m = _manuscripts[index];
          return _buildManuscriptRow(m, _expandedMsId == m.id, index);
        },
      ),
    );
  }

  Widget _buildManuscriptRow(Manuscript m, bool expanded, int index) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () => _toggleExpand(m.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.md,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    m.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: context.palette.textPrimary,
                    ),
                  ),
                ),
                Icon(
                  expanded ? Icons.expand_more : Icons.chevron_right,
                  size: 20,
                  color: expanded
                      ? context.palette.primary
                      : context.palette.disabledText,
                ),
              ],
            ),
          ),
        ),
        if (expanded) _buildChapters(m.id),
        if (index < _manuscripts.length - 1)
          Divider(height: 1, color: context.palette.borderSoft),
      ],
    );
  }

  Widget _buildChapters(String manuscriptId) {
    final chapters = _chaptersMap[manuscriptId] ?? const <Chapter>[];
    if (chapters.isEmpty) {
      return _buildEmptyChapters();
    }
    final visibleCount =
        (chapters.length <
            (_visibleCountMap[manuscriptId] ?? UILimits.chapterListInitial))
        ? chapters.length
        : (_visibleCountMap[manuscriptId] ?? UILimits.chapterListInitial);
    final visibleChapters = chapters.take(visibleCount).toList();
    final hasMore = visibleCount < chapters.length;

    return Container(
      color: context.palette.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final ch in visibleChapters) ...[
            _buildChapterRow(manuscriptId, ch),
            Divider(height: 1, color: context.palette.borderLight),
          ],
          if (hasMore)
            _buildLoadMore(manuscriptId, chapters.length - visibleCount),
        ],
      ),
    );
  }

  Widget _buildEmptyChapters() {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Text(
        '暂无章节',
        style: TextStyle(fontSize: 13, color: context.palette.disabledText),
      ),
    );
  }

  Widget _buildChapterRow(String manuscriptId, Chapter ch) {
    return InkWell(
      onTap: () => _handleSelect(manuscriptId, ch),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ch.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      color: context.palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${ch.wordCount} 字',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.palette.disabledText,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: context.palette.primary),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadMore(String manuscriptId, int remaining) {
    return InkWell(
      onTap: () => _loadMore(manuscriptId),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Text(
          '加载更多（$remaining 章未显示）',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: context.palette.primary,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
