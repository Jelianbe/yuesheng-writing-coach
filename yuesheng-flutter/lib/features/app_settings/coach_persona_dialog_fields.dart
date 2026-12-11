// ─────────────────────────────────────────────────────────────
// coach_persona_dialog_fields — 自定义教练对话框的**表单视图层**
//
// C1-3 第 1 批（只拆视图）：本文件只做表单 Widget 组装，不含 setState /
// 写库 / 发请求；保存、AI 润色、试听、系统档派生、角色预设回填等动作全部
// 留在 coach_selector_card.dart 的对话框 State 内，一行逻辑不改。
//
// 表单控制器、加载/试听态、结构化偏好取值与各动作回调由 State 经构造函数
// 显式传入；本文件不持有任何原 State 的私有状态。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../data/coach_persona_templates.dart';
import '../../types/coach_persona.dart';
import '../../types/coach_persona_seed.dart';
import '../../widgets/yue_sheet.dart';

/// 自定义教练表单视图（纯展示）。控制器、状态标志与回调全部由对话框 State 传入。
class CoachPersonaFormView extends StatelessWidget {
  const CoachPersonaFormView({
    super.key,
    required this.isEdit,
    required this.nameCtrl,
    required this.labelCtrl,
    required this.promptCtrl,
    required this.thresholdCtrl,
    required this.expressionDensity,
    required this.questionPreference,
    required this.bufferWord,
    required this.emojiAllowed,
    required this.auditionResult,
    required this.advancedOpen,
    required this.isPolishing,
    required this.isAuditioning,
    required this.onSave,
    required this.onPolish,
    required this.onAudition,
    required this.onDeriveFromSystem,
    required this.onApplyCharacterPreset,
    required this.onToggleAdvanced,
    required this.onSelectExpressionDensity,
    required this.onSelectQuestionPreference,
    required this.onSelectBufferWord,
    required this.onSelectEmoji,
  });

  final bool isEdit;
  final TextEditingController nameCtrl;
  final TextEditingController labelCtrl;
  final TextEditingController promptCtrl;
  final TextEditingController thresholdCtrl;

  // ADR-C132 批3（A 结构化偏好）：可空 = 不指定（不覆盖默认）。
  final String? expressionDensity;
  final String? questionPreference;
  final String? bufferWord;
  final bool? emojiAllowed;

  final String? auditionResult;
  final bool advancedOpen;
  final bool isPolishing;
  final bool isAuditioning;

  final VoidCallback onSave;
  final VoidCallback onPolish;
  final VoidCallback onAudition;
  final ValueChanged<String> onDeriveFromSystem;
  final ValueChanged<CharacterPresetTemplate> onApplyCharacterPreset;
  final VoidCallback onToggleAdvanced;
  final ValueChanged<String?> onSelectExpressionDensity;
  final ValueChanged<String?> onSelectQuestionPreference;
  final ValueChanged<String?> onSelectBufferWord;
  final ValueChanged<bool?> onSelectEmoji;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return YueSheetScaffold(
      title: isEdit ? '编辑自定义教练' : '新建自定义教练',
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('取消', style: TextStyle(color: palette.textSecondary)),
        ),
        TextButton(onPressed: onSave, child: const Text('保存')),
      ],
      child: _fields(context),
    );
  }

  /// 对话框字段列（派生入口 / 名称 / 语气 / 高级折叠区）。
  /// 名称是唯一主字段；大多数用户到此为止，其余收进折叠区。
  Widget _fields(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // ADR-C132 批3（B）：仅新建态提供「从系统档开始」派生入口。
      if (!isEdit) _deriveRow(context),
      _field(nameCtrl, '名称', '给教练起个名字，如：毒舌编辑'),
      const SizedBox(height: 12),
      _toneField(context),
      if (auditionResult != null) _auditionResultBox(context),
      const SizedBox(height: 4),
      _advancedToggle(context),
      if (advancedOpen) ..._advancedFields(context),
    ],
  );

  /// 新建态「从系统档开始」入口（B 派生，静态模板）。
  Widget _deriveRow(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '从系统档开始',
            style: TextStyle(fontSize: 12, color: palette.textSecondary),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final p in builtInCoachPersonas) ...[
                _deriveChip(palette, p),
                const SizedBox(width: 8),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _deriveChip(AppPalette palette, CoachPersona p) => InkWell(
    onTap: () => onDeriveFromSystem(p.id),
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: palette.border),
      ),
      child: Text(
        p.name,
        style: TextStyle(fontSize: 12, color: palette.textPrimary),
      ),
    ),
  );

  /// 试听结果展示框（口吻示范，仅展示不写回）。
  Widget _auditionResultBox(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '口吻示范（仅预览，不会自动保存）',
            style: TextStyle(fontSize: 11, color: palette.textTertiary),
          ),
          const SizedBox(height: 4),
          Text(
            auditionResult ?? '',
            style: TextStyle(fontSize: 13, color: palette.textPrimary),
          ),
        ],
      ),
    );
  }

  /// 语气设定段（文本框 + AI 润色 / 试听按钮）。
  /// 按钮仅辅助丰满用户自己填的内容，不代写教练对用户的输出（R-009）。
  Widget _toneField(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: promptCtrl,
        maxLines: 3,
        decoration: const InputDecoration(
          labelText: '语气设定（选填）',
          hintText: '希望教练怎么说话？如：犀利直接，不许废话。留空则用默认语气',
        ),
      ),
      const SizedBox(height: 8),
      if (kCharacterPresetTemplates.isNotEmpty) _characterPresetRow(context),
      const SizedBox(height: 6),
      Row(
        children: [
          _polishButton(context.palette),
          const SizedBox(width: 12),
          _auditionButton(context.palette),
        ],
      ),
    ],
  );

  /// 角色预设便捷入口（试听效果测试用）：点 chip 把预设语气文本填入语气框
  ///（覆盖当前内容，用户可继续编辑）。只填框不写回，保存仍走现有流程；
  /// 新建态与编辑态均可点（纯填框便捷入口，不碰系统档/不落库）。
  Widget _characterPresetRow(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '角色预设（试听用）',
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final t in kCharacterPresetTemplates) ...[
              _characterPresetChip(palette, t),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ],
    );
  }

  Widget _characterPresetChip(AppPalette palette, CharacterPresetTemplate t) =>
      InkWell(
        onTap: () => onApplyCharacterPreset(t),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(color: palette.border),
          ),
          child: Text(
            t.displayName,
            style: TextStyle(fontSize: 12, color: palette.textPrimary),
          ),
        ),
      );

  /// 试听按钮（加载态内联转圈）。
  Widget _auditionButton(AppPalette palette) => TextButton.icon(
    onPressed: isAuditioning ? null : onAudition,
    icon: isAuditioning
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.graphic_eq, size: 18),
    label: Text(isAuditioning ? '试听中…' : '试听语气'),
    style: TextButton.styleFrom(
      padding: EdgeInsets.zero,
      foregroundColor: palette.primary,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );

  /// AI 润色按钮（加载态内联转圈）。
  Widget _polishButton(AppPalette palette) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: isPolishing ? null : onPolish,
      icon: isPolishing
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.auto_awesome, size: 18),
      label: Text(isPolishing ? '润色中…' : 'AI 润色'),
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        foregroundColor: palette.primary,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
  );

  /// 「高级选项」折叠开关行。
  Widget _advancedToggle(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onToggleAdvanced,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              advancedOpen ? Icons.expand_less : Icons.expand_more,
              size: 18,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 4),
            Text(
              '高级选项',
              style: TextStyle(fontSize: 13, color: palette.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  /// 折叠区字段（结构化偏好 / 列表简介 / 直接讲解阈值）。
  List<Widget> _advancedFields(BuildContext context) => [
    _structuredPrefs(context),
    const SizedBox(height: 16),
    _field(labelCtrl, '列表简介（选填，仅展示）', '显示在教练列表的副标题，如：犀利、直给'),
    const SizedBox(height: 12),
    TextField(
      controller: thresholdCtrl,
      keyboardType: TextInputType.number,
      decoration: const InputDecoration(
        labelText: '直接讲解阈值',
        helperText: '一次诊断超过该数量的症候时，当轮逐条直接说明（默认 5）',
      ),
    ),
    const SizedBox(height: 12),
  ];

  /// ADR-C132 批3（A 结构化偏好）：四组可空单选（点选已选项 = 取消 = 不指定）。
  /// 全部不指定 = 注入层不覆盖默认（与旧人格行为逐字节一致）。
  Widget _structuredPrefs(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._structuredPrefsHeader(palette),
        const SizedBox(height: 8),
        _prefSeg<String>(
          context: context,
          label: '表达密度',
          options: const {'low': '简洁', 'medium': '适中', 'high': '铺陈'},
          selected: expressionDensity,
          onSelect: onSelectExpressionDensity,
        ),
        const SizedBox(height: 10),
        _prefSeg<String>(
          context: context,
          label: '提问直给偏好',
          options: const {'question': '倾向提问', 'direct': '倾向直给'},
          selected: questionPreference,
          onSelect: onSelectQuestionPreference,
          helper: '只是表达倾向，全局「教学方式」开关仍优先',
        ),
        const SizedBox(height: 10),
        _prefSeg<String>(
          context: context,
          label: '缓冲词',
          options: const {'none': '避免', 'light': '克制', 'warm': '温和'},
          selected: bufferWord,
          onSelect: onSelectBufferWord,
        ),
        const SizedBox(height: 10),
        _prefSeg<bool>(
          context: context,
          label: 'emoji',
          options: const {true: '允许', false: '禁用'},
          selected: emojiAllowed,
          onSelect: onSelectEmoji,
        ),
        const SizedBox(height: 4),
        Text(
          '提示：可点「试听语气」感受这些偏好组合出来的口吻。',
          style: TextStyle(fontSize: 11, color: palette.textTertiary),
        ),
      ],
    );
  }

  /// 结构化偏好区块的标题与副标题。
  List<Widget> _structuredPrefsHeader(AppPalette palette) => [
    Text(
      '结构化偏好（选填）',
      style: TextStyle(fontSize: 13, color: palette.textSecondary),
    ),
    const SizedBox(height: 4),
    Text(
      '比语气设定更精确的约束；不选则用默认。',
      style: TextStyle(fontSize: 11, color: palette.textTertiary),
    ),
  ];

  /// 单个结构化偏好选择组（可空单选）。
  Widget _prefSeg<T>({
    required BuildContext context,
    required String label,
    required Map<T, String> options,
    required T? selected,
    required ValueChanged<T?> onSelect,
    String? helper,
  }) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: palette.textPrimary)),
        const SizedBox(height: 4),
        SegmentedButton<T>(
          segments: [
            for (final e in options.entries)
              ButtonSegment(value: e.key, label: Text(e.value)),
          ],
          selected: {if (selected != null) selected},
          emptySelectionAllowed: true,
          multiSelectionEnabled: false,
          showSelectedIcon: false,
          style: ButtonStyle(
            visualDensity: VisualDensity.compact,
            textStyle: WidgetStatePropertyAll(
              TextStyle(fontSize: 12, color: palette.textPrimary),
            ),
          ),
          onSelectionChanged: (s) => onSelect(s.isEmpty ? null : s.first),
        ),
        if (helper != null) ...[
          const SizedBox(height: 2),
          Text(
            helper,
            style: TextStyle(fontSize: 11, color: palette.textTertiary),
          ),
        ],
      ],
    );
  }

  Widget _field(TextEditingController ctrl, String label, String hint) =>
      TextField(
        controller: ctrl,
        decoration: InputDecoration(labelText: label, hintText: hint),
      );
}
