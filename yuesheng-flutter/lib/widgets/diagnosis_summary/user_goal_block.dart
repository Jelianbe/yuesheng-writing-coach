// ─────────────────────────────────────────────────────────────
// UserGoalBlock — 诊断摘要卡「本章练习项」区块（T-20261219-21）
//
// 为什么单独成文件：摘要卡本体已 472 行，R-019 文件级声明是 ≤500 行
// （存量容差 ≤500 行档 +10/批）。本块含勾选态与作用域清理，约 90 行，
// 塞回卡体会直接顶穿 500 行 ⇒ 按 `.ai/STATE.md §六` 登记后独立成文件。
//
// 口径：
// · 缺键 / 空列表 ⇒ **整块不渲染**（不造空区，与剧情层空态同口径）；
// · 勾选态**只在会话内存**：不写回 payload（写回即落库）、换章即清、重启即失；
// · 勾选身份按**练习项文本**，不用下标 —— 换轮次/重试后条目增删会让下标错位；
// · 文案**刻意不含裸「目标」二字**：目标字数属 `GoalDialog` 的作品规划面。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../theme/app_typography.dart';

/// 本章练习项区块 Key（缺键 / 空 / 畸形 ⇒ 整块不渲染，此 Key 不出现）。
const Key kUserGoalBlockKey = Key('diagnosis-current-goals');

/// 单条练习项勾选 Key（下标式，仅供测试定位；勾选身份仍按文本）。
Key userGoalItemKey(int index) => Key('diagnosis-current-goal-$index');

/// 区块标题（授权文案）。**刻意不含「目标」二字**：目标字数属 `GoalDialog`
/// 的作品规划面，与本块（诊断轮次给学员的练习项）是两件事，文案不得混用。
const String kUserGoalBlockTitle = '本章练习项';

/// 摘要卡内的练习项勾选区块（视图层的本地交互，零状态外泄）。
class UserGoalBlock extends StatefulWidget {
  /// 已净化的练习项（调用方给 `payload.goals`：逐条 trim、丢空、全空 ⇒ const []）。
  final List<String> items;

  /// 勾选态作用域键（本轮诊断 id + 章名）。变了即「换章 / 换轮」⇒ 清空勾选。
  final String scopeKey;

  const UserGoalBlock({super.key, required this.items, required this.scopeKey});

  @override
  State<UserGoalBlock> createState() => _UserGoalBlockState();
}

class _UserGoalBlockState extends State<UserGoalBlock> {
  final Set<String> _checked = <String>{};
  String? _scope;

  /// 作用域变了就清空勾选；同一作用域内重建（setState / 父级重建）**保留**。
  void _syncScope() {
    if (_scope == widget.scopeKey) return;
    _scope = widget.scopeKey;
    _checked.clear();
  }

  @override
  void initState() {
    super.initState();
    _syncScope();
  }

  @override
  void didUpdateWidget(covariant UserGoalBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncScope();
  }

  @override
  Widget build(BuildContext context) {
    _syncScope();
    if (widget.items.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: kUserGoalBlockKey,
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(kUserGoalBlockTitle, style: context.text.caption),
          for (var i = 0; i < widget.items.length; i++)
            _buildItem(context, i, widget.items[i]),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, int index, String text) {
    final checked = _checked.contains(text);
    return InkWell(
      key: userGoalItemKey(index),
      onTap: () => setState(() {
        if (checked) {
          _checked.remove(text);
        } else {
          _checked.add(text);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              checked ? Icons.check_box : Icons.check_box_outline_blank,
              size: 18,
              color: checked ? context.palette.primary : context.palette.border,
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                text,
                style: context.text.subBody.copyWith(
                  decoration: checked ? TextDecoration.lineThrough : null,
                  color: checked ? context.palette.textTertiary : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
