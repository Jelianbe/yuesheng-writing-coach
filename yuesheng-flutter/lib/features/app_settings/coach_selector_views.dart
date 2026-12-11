// ─────────────────────────────────────────────────────────────
// coach_selector_views — 教练人格选人卡的**视图层**
//
// C1-3 第 1 批（只拆视图）：本文件只做 Widget 组装，不含 setState / 写库 /
// 发请求；读库、选人、开关模式、增删改、弹对话框、调模型等动作全部留在
// coach_selector_card.dart 的 State 内，一行逻辑不改。
//
// 视图所需数据（当前激活项 / 人格列表 / 教学方式）与回调（选人 / 切方式 /
// 编辑 / 删除 / 阈值调音）由 State 经构造函数显式传入；本文件不持有任何
// 原 State 的私有状态。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../types/coach_persona.dart';
import '../../types/teaching_types.dart';

/// 选人卡视图（纯展示）。数据与回调全部由 [CoachSelectorCard] 的 State 传入。
class CoachSelectorCardView extends StatelessWidget {
  const CoachSelectorCardView({
    super.key,
    required this.activeId,
    required this.personas,
    required this.mode,
    required this.onSelect,
    required this.onSelectMode,
    required this.onEditPersona,
    required this.onDeletePersona,
    required this.onEditThreshold,
  });

  /// 当前激活人格 id（可能为 null，加载态已由父层拦截）。
  final String? activeId;

  /// 展示列表：系统预设在前，用户预设在后。
  final List<CoachPersona> personas;

  /// 当前教学方式。
  final TeachingMode mode;

  final ValueChanged<String> onSelect;
  final ValueChanged<TeachingMode> onSelectMode;
  final ValueChanged<CoachPersona?> onEditPersona;
  final ValueChanged<CoachPersona> onDeletePersona;
  final ValueChanged<CoachPersona> onEditThreshold;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: palette.surfaceWhite,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _selectorHeaderRow(palette),
          const SizedBox(height: 4),
          Text(
            '对新会话生效；已锁定态度的会话保持不变。',
            style: TextStyle(fontSize: 13, color: palette.textTertiary),
          ),
          const SizedBox(height: 12),
          for (final persona in personas)
            _selectorPersonaRow(
              context,
              persona: persona,
              selected: persona.id == activeId,
              onTap: () => onSelect(persona.id),
              onEdit: persona.isSystem ? null : () => onEditPersona(persona),
              onDelete: persona.isSystem
                  ? null
                  : () => onDeletePersona(persona),
              onEditThreshold: persona.isSystem
                  ? () => onEditThreshold(persona)
                  : null,
            ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: () => onEditPersona(null),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('自定义教练'),
            style: TextButton.styleFrom(alignment: Alignment.centerLeft),
          ),
          const SizedBox(height: 12),
          _modeSection(context, palette),
        ],
      ),
    );
  }

  /// build 的教学方式区块（正交于人格档）。
  Widget _modeSection(BuildContext context, AppPalette palette) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _modeHeaderRow(palette),
      const SizedBox(height: 4),
      Text(
        '决定教练用提问引导，还是直接给答案。与上方人格正交。',
        style: TextStyle(fontSize: 13, color: palette.textTertiary),
      ),
      const SizedBox(height: 10),
      _modeToggle(context, palette),
    ],
  );

  Widget _selectorHeaderRow(AppPalette palette) => Row(
    children: [
      Icon(Icons.psychology_outlined, size: 18, color: palette.primary),
      const SizedBox(width: 6),
      Text(
        '教练人格',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
        ),
      ),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: palette.primarySoft,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(
          '全局',
          style: TextStyle(fontSize: 11, color: palette.primary),
        ),
      ),
    ],
  );

  Widget _selectorPersonaRow(
    BuildContext context, {
    required CoachPersona persona,
    required bool selected,
    required VoidCallback onTap,
    required VoidCallback? onEdit,
    required VoidCallback? onDelete,
    VoidCallback? onEditThreshold,
  }) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: _personaDecoration(palette, selected),
        child: Row(
          children: [
            _personaDot(palette, persona),
            const SizedBox(width: 10),
            _coachNameDesc(
              palette,
              persona.name,
              '${persona.isSystem ? '' : '自定义 · '}${persona.label}',
              // ADR-C132 批3（R8）：自定义人格语气留空 → 徽标提示回退默认。
              showEmptyToneBadge:
                  !persona.isSystem &&
                  persona.systemPromptFragment.trim().isEmpty,
            ),
            ..._personaTrailing(
              palette,
              selected,
              persona,
              onEdit,
              onDelete,
              onEditThreshold,
            ),
          ],
        ),
      ),
    );
  }

  /// _personaRow 的卡片配色（选中态高亮底色 + 描边）。
  BoxDecoration _personaDecoration(AppPalette palette, bool selected) {
    return BoxDecoration(
      color: selected ? palette.primarySoft : palette.surface,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      border: Border.all(color: selected ? palette.primary : palette.border),
    );
  }

  Widget _personaDot(AppPalette palette, CoachPersona persona) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      color: _personaColor(palette, persona),
      shape: BoxShape.circle,
    ),
  );

  /// _personaRow 的尾随操作图标（勾选/删除/阈值调音）。
  List<Widget> _personaTrailing(
    AppPalette palette,
    bool selected,
    CoachPersona persona,
    VoidCallback? onEdit,
    VoidCallback? onDelete,
    VoidCallback? onEditThreshold,
  ) {
    final isCustom = !persona.isSystem;
    final list = <Widget>[
      if (selected) Icon(Icons.check_circle, size: 18, color: palette.primary),
    ];
    if (isCustom && onEdit != null)
      list.add(_personaEditButton(palette, onEdit));
    if (isCustom && onDelete != null) {
      list.add(_personaDeleteButton(palette, onDelete));
    }
    if (onEditThreshold != null) {
      list.add(_personaThresholdButton(palette, onEditThreshold));
    }
    return list;
  }

  /// 自定义人格「编辑」入口（铅笔图标）。
  Widget _personaEditButton(AppPalette palette, VoidCallback onEdit) =>
      _personaIconButton(
        palette,
        icon: Icons.edit_outlined,
        onTap: onEdit,
        tooltip: '编辑',
      );

  /// 自定义人格「删除」入口。
  Widget _personaDeleteButton(AppPalette palette, VoidCallback onDelete) =>
      _personaIconButton(
        palette,
        icon: Icons.delete_outline,
        onTap: onDelete,
        tooltip: '删除',
      );

  /// 系统预设「阈值调音」入口。
  Widget _personaThresholdButton(
    AppPalette palette,
    VoidCallback onEditThreshold,
  ) => _personaIconButton(
    palette,
    icon: Icons.tune,
    onTap: onEditThreshold,
    tooltip: '阈值调音',
  );

  Widget _personaIconButton(
    AppPalette palette, {
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
  }) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Icon(icon, size: 18, color: palette.textTertiary),
      ),
    ),
  );

  Widget _coachNameDesc(
    AppPalette palette,
    String name,
    String desc, {
    bool showEmptyToneBadge = false,
  }) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            if (showEmptyToneBadge) ...[
              const SizedBox(width: 6),
              _emptyToneBadge(palette),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          desc,
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
      ],
    ),
  );

  /// ADR-C132 批3（R8 徽标）：空语气自定义人格 → 「将使用默认语气」。
  /// 对应实测回退语义 = 当前激活态度档（skill_dispatcher 空 fragment 回退）。
  Widget _emptyToneBadge(AppPalette palette) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: palette.surface,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      border: Border.all(color: palette.divider),
    ),
    child: Text(
      '将使用默认语气',
      style: TextStyle(fontSize: 10, color: palette.textTertiary),
    ),
  );

  Widget _modeHeaderRow(AppPalette palette) => Row(
    children: [
      Icon(Icons.help_outline, size: 18, color: palette.primary),
      const SizedBox(width: 6),
      Text(
        '教学方式',
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
        ),
      ),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: palette.primarySoft,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(
          '全局',
          style: TextStyle(fontSize: 11, color: palette.primary),
        ),
      ),
    ],
  );

  Widget _modeToggle(BuildContext context, AppPalette palette) => Row(
    children: [
      _modeChip(
        context,
        mode: TeachingMode.socratic,
        name: '疑问式',
        desc: '用提问引导你自己发现，不直接给答案',
        selected: mode == TeachingMode.socratic,
        onTap: () => onSelectMode(TeachingMode.socratic),
      ),
      const SizedBox(width: 8),
      _modeChip(
        context,
        mode: TeachingMode.direct,
        name: '直接说',
        desc: '直接指出问题与改法，不绕弯',
        selected: mode == TeachingMode.direct,
        onTap: () => onSelectMode(TeachingMode.direct),
      ),
    ],
  );

  Widget _modeChip(
    BuildContext context, {
    required TeachingMode mode,
    required String name,
    required String desc,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          decoration: _modeChipDecoration(palette, selected),
          child: _modeChipBody(palette, name, desc, selected),
        ),
      ),
    );
  }

  BoxDecoration _modeChipDecoration(AppPalette palette, bool selected) =>
      BoxDecoration(
        color: selected ? palette.primarySoft : palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: selected ? palette.primary : palette.border),
      );

  Widget _modeChipBody(
    AppPalette palette,
    String name,
    String desc,
    bool selected,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            name,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const Spacer(),
          if (selected)
            Icon(Icons.check_circle, size: 18, color: palette.primary),
        ],
      ),
      const SizedBox(height: 2),
      Text(desc, style: TextStyle(fontSize: 12, color: palette.textSecondary)),
    ],
  );
}

/// 人格态度色映射（系统预设按态度档取色，用户预设统一 primary）。
Color _personaColor(AppPalette p, CoachPersona persona) {
  if (persona.isSystem) {
    return switch (persona.attitudeLevel) {
      AttitudeLevel.gentle => p.l1Text,
      AttitudeLevel.yuesheng => p.l2Text,
      AttitudeLevel.sensei => p.l3Text,
    };
  }
  return p.primary;
}

/// 删除自定义教练前二次确认对话框（不可逆操作，避免误触垃圾桶一键删除）。
///
/// 输入项：教练名、是否当前激活；确认 / 取消经 `Navigator.pop` 回传，
/// 持久化与回退编排由调用方处理。
class DeletePersonaConfirmDialog extends StatelessWidget {
  const DeletePersonaConfirmDialog({
    super.key,
    required this.personaName,
    required this.isActive,
  });

  final String personaName;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('删除自定义教练'),
      content: Text(
        '确认删除「$personaName」？此操作不可恢复。'
        '${isActive ? '\n\n当前正在使用，删除后将回退到系统预设「温柔语气」。' : ''}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('删除'),
        ),
      ],
    );
  }
}
