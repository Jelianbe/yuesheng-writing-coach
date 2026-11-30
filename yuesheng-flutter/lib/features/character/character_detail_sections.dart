// ─────────────────────────────────────────────────────────────
// CharacterDetailSections — 角色详情页的展示型区块（C78 批次3）
//
// 全部为无状态纯展示组件：数据与回调由详情页传入，不持有数据库访问。
// 拆分理由（真分解）：详情页的状态/加载/动作与本文件的渲染职责分离，
// 双方各自守住 R-019 函数 ≤50 行 / 文件 ≤300 行硬上限。
//
// F05 跨章核对卡已迁至 character_conflicts_card.dart；本文件 export 保持
// 既有导入路径不变。卡内文案仍不消费 ConflictObservation.description，
// 避免 AI 注入措辞与呈现层耦合（ADR-C78 §6 措辞分家）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../types/character_types.dart';
import '../../utils/chapter_number.dart';
import 'character_assertion_tile.dart';
import '../../theme/app_typography.dart';

export 'character_conflicts_card.dart';

/// 头部卡：名字 + 并入主角色入口 + 别名行 + 元信息
class CharacterHeaderCard extends StatelessWidget {
  final String name;
  final List<String> aliases;
  final int assertionCount;

  /// `character_fact.first_seen_chapter` —— **身份键**（`chapter.sortOrder`），
  /// 不是展示号；必须经 [chapterNoMap] 解析（ADR-C95 裁定 4 / `N12-F3a`）。
  final int? firstSeenChapter;

  /// `sortOrder → 展示章号(1 基)`（[buildChapterNoMap] 产出）。
  final Map<int, int> chapterNoMap;
  final bool mergeEnabled;
  final VoidCallback onMerge;
  final VoidCallback onEditAliases;

  const CharacterHeaderCard({
    super.key,
    required this.name,
    required this.aliases,
    required this.assertionCount,
    required this.firstSeenChapter,
    required this.chapterNoMap,
    required this.mergeEnabled,
    required this.onMerge,
    required this.onEditAliases,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(name, style: context.text.titleLg)),
                TextButton.icon(
                  onPressed: mergeEnabled ? onMerge : null,
                  icon: const Icon(Icons.merge, size: 16),
                  label: const Text('并入主角色'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            _buildAliasRow(context),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '首次登场：${chapterLabel(chapterNoMap, firstSeenChapter) ?? '未知'}'
              ' · 断言 $assertionCount 条',
              style: context.text.caption,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAliasRow(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('别名', style: context.text.caption),
        if (aliases.isEmpty)
          Text('暂无', style: context.text.caption)
        else
          for (final alias in aliases)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: context.palette.surface,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Text(alias, style: context.text.caption),
            ),
        GestureDetector(
          onTap: onEditAliases,
          child: Text(
            '编辑+',
            style: TextStyle(
              fontSize: 12,
              color: context.palette.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// FR-10 最近批次横幅：如实标注「按落库时间过滤」
class CharacterRecentBanner extends StatelessWidget {
  final int visibleCount;
  final VoidCallback onShowAll;

  const CharacterRecentBanner({
    super.key,
    required this.visibleCount,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      width: double.infinity,
      color: context.palette.primarySoft,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '正在查看最近批次沉淀（$visibleCount 条，按落库时间过滤）',
              style: context.text.caption.copyWith(
                color: context.palette.l1Text,
              ),
            ),
          ),
          GestureDetector(
            onTap: onShowAll,
            child: Text(
              '查看全部',
              style: TextStyle(fontSize: 12, color: context.palette.primary),
            ),
          ),
        ],
      ),
    );
  }
}

/// FR-9 一键清除本章旧版断言（章号 → stale 条数）
///
/// `N12-F3b` phase 2：`staleByChapter` 的 **key 是身份**（`chapterSortOrder` 优先），
/// 与 `FactStaleService.clearStaleChapter` → `_markAssertions` 的匹配口径
/// （`a.chapterIdentity == chapterNo`）**同源** —— 此前 key 取 `a.chapter`，
/// 新行上两者不等 ⇒ 按钮点了清 0 条（静默失效），本批一并修正。
class CharacterStaleClearBar extends StatelessWidget {
  final Map<int, int> staleByChapter;

  /// `sortOrder → 展示章号(1 基)`（`N12-F3b` phase 2：显示侧只吃身份）。
  final Map<int, int> chapterNoMap;

  final ValueChanged<int> onClear;

  const CharacterStaleClearBar({
    super.key,
    required this.staleByChapter,
    required this.chapterNoMap,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    if (staleByChapter.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        children: [
          for (final entry in staleByChapter.entries)
            OutlinedButton.icon(
              onPressed: () => onClear(entry.key),
              icon: const Icon(Icons.auto_delete_outlined, size: 16),
              label: Text(_label(entry.key, entry.value)),
            ),
        ],
      ),
    );
  }

  /// 无章标（无身份 / 该章已删）⇒ 只说数量，**不编造一个数字**。
  String _label(int identity, int count) {
    final chapter = chapterLabel(chapterNoMap, identity);
    return chapter == null ? '清除旧版断言 ($count)' : '清除$chapter旧版断言 ($count)';
  }
}

/// 断言按属性分组卡（含每组的「+ 补充」入口）
class CharacterAssertionGroups extends StatelessWidget {
  final List<CharacterAssertion> assertions;

  /// `sortOrder → 展示章号(1 基)`（`N12-F3b` phase 2：下传给每条断言瓦片）。
  final Map<int, int> chapterNoMap;

  final Future<String?> Function(CharacterAssertion) resolveOriginalText;
  final ValueChanged<CharacterAssertion> onReject;
  final ValueChanged<CharacterAssertion> onCorrect;
  final ValueChanged<String?> onSupplement;

  const CharacterAssertionGroups({
    super.key,
    required this.assertions,
    required this.chapterNoMap,
    required this.resolveOriginalText,
    required this.onReject,
    required this.onCorrect,
    required this.onSupplement,
    this.onToggleNegative,
  });

  /// 负断言开关（仅 rejected 断言显示；null = 不显示开关）
  final void Function(CharacterAssertion assertion, bool value)?
  onToggleNegative;

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<CharacterAssertion>>{};
    for (final a in assertions) {
      groups.putIfAbsent(a.attribute, () => []).add(a);
    }
    return Card(
      margin: const EdgeInsets.only(top: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (groups.isEmpty)
              Text('暂无断言', style: context.text.body)
            else
              for (final entry in groups.entries)
                _buildGroup(context, entry.key, entry.value),
          ],
        ),
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context,
    String attribute,
    List<CharacterAssertion> items,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$attribute (${items.length})',
                  style: context.text.title,
                ),
              ),
              TextButton.icon(
                onPressed: () => onSupplement(attribute),
                icon: const Icon(Icons.add, size: 14),
                label: const Text('补充'),
              ),
            ],
          ),
          for (final a in items)
            CharacterAssertionTile(
              assertion: a,
              chapterNoMap: chapterNoMap,
              resolveOriginalText: () => resolveOriginalText(a),
              onReject: () => onReject(a),
              onCorrect: () => onCorrect(a),
              onToggleNegative: onToggleNegative == null
                  ? null
                  : (v) => onToggleNegative!(a, v),
            ),
        ],
      ),
    );
  }
}
