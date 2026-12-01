// ─────────────────────────────────────────────────────────────
// SaveStatusRow — ⋮ 菜单保存状态行（从 writing_menu_body.dart 真分解）
//
// T-20261130-03 A 案：入口接线使 writing_menu_body.dart 由 300 → 305 行，
// 越过 R-019 文件级 300 行硬限（该文件恰在 300，未入基线 ⇒ 变胖即新增违规）。
// 本类无宿主 State 依赖、无跨文件私有引用，按「独立类 / 独立文件」真分解
// （非 part / 非 extension），逐字迁移、零行为变更；writing_menu_body.dart
// 单向往本文件 import，无循环依赖。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../theme/app_typography.dart';

// ── 保存状态行：12sp 灰字，无点击 ──
class SaveStatusRow extends StatelessWidget {
  final DateTime? lastSavedAt;

  const SaveStatusRow({super.key, required this.lastSavedAt});

  String _formatTime(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final text = lastSavedAt != null
        ? '✓ 已保存 ${_formatTime(lastSavedAt!)}'
        : '未保存';
    return SizedBox(
      height: 48,
      width: double.infinity,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text, style: context.text.caption),
      ),
    );
  }
}
