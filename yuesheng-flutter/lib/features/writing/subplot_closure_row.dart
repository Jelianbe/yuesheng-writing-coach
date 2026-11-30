// ─────────────────────────────────────────────────────────────
// SubplotClosureRow / SubplotClosureRowTile — 支线清单的单行数据与呈现
//
// 由 subplot_closure_sheet.dart 真分解出的独立类（非 part / 非 extension）：
// 宿主只管加载与会话态，单向 import 本文件，无循环依赖。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_theme.dart';

/// 一条清单行：检测器观察项 + 会话内「有意不收」标记。
class SubplotClosureRow {
  final String name;
  final String description;
  final String? excerpt;
  final bool intentionallyUnclosed;

  const SubplotClosureRow({
    required this.name,
    required this.description,
    required this.excerpt,
    required this.intentionallyUnclosed,
  });
}

/// 单行卡片：展示名称 / 检测描述 / 证据（或诚实缺证）/ 三个动作之二。
class SubplotClosureRowTile extends StatelessWidget {
  final SubplotClosureRow row;
  final VoidCallback onToggle;
  final VoidCallback onViewRecord;

  const SubplotClosureRowTile({
    super.key,
    required this.row,
    required this.onToggle,
    required this.onViewRecord,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(row.name, style: AppTextStyles.title)),
                _statusTag(),
              ],
            ),
            const SizedBox(height: AppSpacing.xxs),
            Text(row.description, style: AppTextStyles.body),
            const SizedBox(height: AppSpacing.xxs),
            Text(row.excerpt ?? '暂未找到记录证据', style: AppTextStyles.caption),
            const SizedBox(height: AppSpacing.xs),
            _actions(),
          ],
        ),
      ),
    );
  }

  Widget _actions() {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 48,
            child: OutlinedButton(
              onPressed: onToggle,
              child: Text(row.intentionallyUnclosed ? '恢复为未处理' : '确认有意不收'),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: SizedBox(
            height: 48,
            child: TextButton(
              onPressed: onViewRecord,
              child: const Text('查看记录'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusTag() {
    final marked = row.intentionallyUnclosed;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: marked ? AppColors.primarySoft : AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        marked ? '有意不收' : '未处理',
        style: AppTextStyles.microCaption.copyWith(
          color: marked ? AppColors.primary : AppColors.textTertiary,
        ),
      ),
    );
  }
}
