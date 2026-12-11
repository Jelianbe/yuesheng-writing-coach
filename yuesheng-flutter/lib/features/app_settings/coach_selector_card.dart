// ─────────────────────────────────────────────────────────────
// coach_selector_card — 教练人格（全局，设置页）
//
// D1/D2 Phase 2：选人卡动态化 —— 列表 = 系统预设（温柔语气/月笙如歌/sensei，
// 来自 CoachPersona 内置 seed）+ 用户自定义预设（来自 app_state KV
// coach_personas_custom）。选择写入 coach_persona_active KV（系统预设双写
// coach_attitude 兼容旧行为），下次启动自动沿用。
// 系统预设态度色沿用 App 既有语义：gentle=l1Text / yuesheng=l2Text / sensei=l3Text；
// 用户预设统一 primary。
//
// C1-3 动作层拆分：本文件只保留**动作编排**（读库/选人/开关模式/增删改/
// 弹对话框/调模型/写库）；卡片与表单的组装视图已外移到 coach_selector_views.dart
// 与 coach_persona_dialog_fields.dart；表单值 → 草稿/预览人格的纯组装下沉到
// coach_persona_draft.dart；阈值编辑对话框外移到 coach_threshold_dialog.dart。
// 动作方法不内联数据组装，仓储读写 / revision 递增 / 弹框 / 提示仍在此 State。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:writingcoach/config/shared_constants.dart';

import '../../data/coach_persona_templates.dart';
import '../../data/repositories/app_state_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/session_providers.dart';
import '../../services/llm_client.dart';
import '../../services/llm_config_storage.dart';
import '../../services/llm_usage.dart';
import '../../services/persona_structured_constraints.dart';
import '../../types/coach_persona.dart';
import '../../types/coach_persona_seed.dart';
import '../../types/teaching_types.dart';
import '../../config/svc_copy.dart';
import '../../widgets/yue_sheet.dart';
import 'coach_persona_dialog_fields.dart';
import 'coach_persona_draft.dart';
import 'coach_persona_prompts.dart';
import 'coach_selector_views.dart';
import 'coach_threshold_dialog.dart';

class CoachSelectorCard extends ConsumerStatefulWidget {
  const CoachSelectorCard({super.key});

  @override
  ConsumerState<CoachSelectorCard> createState() => _CoachSelectorCardState();
}

class _CoachSelectorCardState extends ConsumerState<CoachSelectorCard> {
  String? _activeId;
  List<CoachPersona> _customs = const [];
  TeachingMode _mode = TeachingMode.socratic;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      final activeId = await repo.getActiveCoachPersonaId();
      final customs = await repo.getCustomCoachPersonas();
      final modeRaw = await repo.getCoachTeachingMode();
      final mode = teachingModeFromRaw(modeRaw);
      if (!mounted) return;
      setState(() {
        _activeId = activeId ?? 'gentle';
        _customs = customs;
        _mode = mode;
        _loading = false;
      });
    } catch (_) {
      // 读不到（测试/异常）→ 不渲染卡片，不阻塞设置页
    }
  }

  /// 展示列表：系统预设在前，用户预设在后。
  List<CoachPersona> get _all => [...builtInCoachPersonas, ..._customs];

  Future<void> _select(String personaId) async {
    try {
      await AppStateRepository(
        ref.read(appDatabaseProvider),
      ).setActiveCoachPersona(personaId);
      // C129（断点 A）：全局教练变更 → 递增 revision，已打开的未锁定对话会话
      // 会经 ref.listen 重新 resolve 全局态度（锁定会话不受影响）。
      ref.read(coachPersonaRevisionProvider.notifier).state++;
      if (mounted) setState(() => _activeId = personaId);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('教练切换'))));
      }
    }
  }

  Future<void> _selectMode(TeachingMode mode) async {
    try {
      await AppStateRepository(
        ref.read(appDatabaseProvider),
      ).setCoachTeachingMode(mode.value);
      // ★ 2026-10-04 同上：教学方式也是全局配置，chat_page 的
      // _loadTeachingMode() 只在会话 bootstrap 时跑一次，不通知就永远读旧值
      // ⇒ 这正是「改了必须重启才刷新」最直接的一条路径。
      ref.read(coachPersonaRevisionProvider.notifier).state++;
      if (mounted) setState(() => _mode = mode);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('教学方式切换'))));
      }
    }
  }

  /// 打开新建/编辑自定义教练对话框；保存后刷新列表。
  Future<void> _openPersonaEditor([CoachPersona? existing]) async {
    final result = await showYueModalBottomSheet<CoachPersona>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CustomPersonaDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      await repo.saveCustomCoachPersona(result);
      final customs = await repo.getCustomCoachPersonas();
      if (!mounted) return;
      setState(() => _customs = customs);
    } on DuplicateCoachPersonaNameException {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已有同名教练，换个名字再保存')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('保存'))));
      }
    }
  }

  Future<void> _deletePersona(CoachPersona persona) async {
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      await repo.removeCustomCoachPersona(persona.id);
      // 删除的正是当前激活项 → 回退系统预设 gentle。
      if (_activeId == persona.id) {
        await repo.setActiveCoachPersona('gentle');
        // C129（断点 A）：激活人格回退 = 全局变更，同样递增 revision。
        ref.read(coachPersonaRevisionProvider.notifier).state++;
      }
      final customs = await repo.getCustomCoachPersonas();
      if (!mounted) return;
      setState(() {
        _customs = customs;
        if (_activeId == persona.id) _activeId = 'gentle';
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('删除'))));
      }
    }
  }

  /// 删除自定义教练前二次确认（不可逆操作，避免误触垃圾桶一键删除）。
  Future<void> _confirmDeletePersona(CoachPersona persona) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => DeletePersonaConfirmDialog(
        personaName: persona.name,
        isActive: persona.id == _activeId,
      ),
    );
    if (confirmed == true && mounted) {
      await _deletePersona(persona);
    }
  }

  /// 打开系统预设的直接说明阈值编辑对话框（Part A 补：系统预设可编辑阈值）。
  ///
  /// R-019：阈值编辑对话框 UI 已拆到 [ThresholdEditDialog]——本函数因
  /// 「改完必须通知已打开会话」的论证注释涨到 54 行（上限 50）。拆的是
  /// **UI 与持久化两个职责**，不是为凑行数的机械切分。
  Future<void> _openThresholdEditor(CoachPersona persona) async {
    final repo = AppStateRepository(ref.read(appDatabaseProvider));
    final current =
        await repo.getCoachPersonaDirectThreshold(persona.id) ??
        persona.directExplainThreshold;
    if (!mounted) return;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) =>
          ThresholdEditDialog(personaName: persona.name, current: current),
    );
    if (result == null || !mounted) return;
    try {
      await repo.setCoachPersonaDirectThreshold(persona.id, result);
      // ★ 2026-10-04 修「教学设置改了必须重启才刷新」：
      // 阈值属**全局教练配置**，此前只有 setActiveCoachPersona 递增 revision，
      // 阈值这条写入路径**只落库不通知** ⇒ 已打开的对话页不知道变了。
      // 与 _select（:79）/_deletePersona（:142）保持同一约定。
      ref.read(coachPersonaRevisionProvider.notifier).state++;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('保存'))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    return CoachSelectorCardView(
      activeId: _activeId,
      personas: _all,
      mode: _mode,
      onSelect: _select,
      onSelectMode: _selectMode,
      onEditPersona: (existing) => _openPersonaEditor(existing),
      onDeletePersona: _confirmDeletePersona,
      onEditThreshold: _openThresholdEditor,
    );
  }
}

/// 自定义人格编辑弹窗（系统预设不可编辑，故不需处理只读态）。
///
/// 2026-09-28 重构（UI + 生效机制）：
///  - 名称 = 唯一必填；语气设定选填，留空 → 注入层自动回退默认态度档
///    （skill_dispatcher._injectPersonaOrAttitude 的 else 分支，机制现成）；
///  - 原「一句话语气描述」实为纯展示副标题（不注入 prompt）→ 改名
///    「列表简介（仅展示）」并移入高级区，消除「在调语气其实没用」的误导；
///  - 原「人设层（D2）」并入语气段（对自定义教练两者都是用户自由文本，
///    注入时相邻两段 ⇒ 合并一段语义等价；注入代码不动，旧数据编辑后自然迁移）；
///  - 阈值与简介一起收进默认收起的「高级选项」折叠区。
class _CustomPersonaDialog extends ConsumerStatefulWidget {
  final CoachPersona? existing;

  const _CustomPersonaDialog({this.existing});

  @override
  ConsumerState<_CustomPersonaDialog> createState() =>
      _CustomPersonaDialogState();
}

class _CustomPersonaDialogState extends ConsumerState<_CustomPersonaDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _labelCtrl;
  late final TextEditingController _promptCtrl;
  late final TextEditingController _thresholdCtrl;
  // ADR-C132 批3（A 结构化偏好）：可空 = 不指定（不覆盖默认）。
  String? _expressionDensity;
  String? _questionPreference;
  String? _bufferWord;
  bool? _emojiAllowed;
  bool _advancedOpen = false;
  bool _isPolishing = false;
  bool _isAuditioning = false;
  String? _auditionResult;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _labelCtrl = TextEditingController(text: e?.label ?? '');
    // 旧数据的 personaLayer 合并进语气框（该字段自 2026-09-28 起不再单独收集）。
    _promptCtrl = TextEditingController(text: composeExistingPromptFragment(e));
    _thresholdCtrl = TextEditingController(
      text: (e?.directExplainThreshold ?? kDefaultDirectExplainThreshold)
          .toString(),
    );
    _expressionDensity = e?.expressionDensity;
    _questionPreference = e?.questionPreference;
    _bufferWord = e?.bufferWordPreference;
    _emojiAllowed = e?.emojiAllowed;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _labelCtrl.dispose();
    _promptCtrl.dispose();
    _thresholdCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先给教练起个名字')));
      return;
    }
    final label = _labelCtrl.text.trim();
    final threshold =
        int.tryParse(_thresholdCtrl.text.trim()) ??
        kDefaultDirectExplainThreshold;
    final persona = buildDraftPersona(
      existing: widget.existing,
      name: name,
      label: label,
      systemPromptFragment: _promptCtrl.text.trim(),
      threshold: threshold,
      expressionDensity: _expressionDensity,
      questionPreference: _questionPreference,
      bufferWordPreference: _bufferWord,
      emojiAllowed: _emojiAllowed,
    );
    Navigator.of(context).pop(persona);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// AI 润色：把用户粗糙的「名字 + 语气想法」发给独立模板，
  /// 返回丰满后的语气设定回填 _promptCtrl。用户仍审阅、可改、可弃（R-009）。
  Future<void> _polish() async {
    final name = _nameCtrl.text.trim();
    final tone = _promptCtrl.text.trim();
    if (name.isEmpty && tone.isEmpty) {
      _snack('先填个名字或几句语气，AI 才能帮你润色');
      return;
    }
    // 免费测试模式检测：未配置 API Key 时无法真调用，提前给引导。
    // 经 provider 读取，失败（如安全存储不可用）按「未配置」降级。
    LlmConfigValues? cfg;
    try {
      cfg = await ref.read(llmConfigResolvedProvider.future);
    } catch (_) {
      _snack('请先在「设置 → API 配置」填好 Key，才能用 AI 润色');
      return;
    }
    if (!mounted) return;
    if (cfg == null) {
      _snack('请先在「设置 → API 配置」填好 Key，才能用 AI 润色');
      return;
    }
    setState(() => _isPolishing = true);
    try {
      await _runPolish(name, tone);
    } catch (_) {
      if (!mounted) return;
      _snack(kOperationFailed('AI 润色', next: '或手动填写'));
    } finally {
      if (mounted) setState(() => _isPolishing = false);
    }
  }

  /// 真正发起 AI 润色请求并把结果回填 _promptCtrl（R-019 拆出）。
  Future<void> _runPolish(String name, String tone) async {
    final client = ref.read(llmClientProvider);
    // C13：标注教练人格 AI 润色链路（在 chatCompletion 入口消费）。
    client.markCallContext(
      const LlmCallContext(purpose: LlmCallPurpose.coachPolish),
    );
    final result = await client.chatCompletion([
      const ChatMessage(role: 'system', content: kCoachPolishSystemPrompt),
      ChatMessage(role: 'user', content: buildPolishUserMessage(name, tone)),
    ], maxTokens: 300);
    if (!mounted) return;
    final polished = result.trim();
    if (polished.isEmpty) {
      _snack('AI 未返回内容，请重试或手动填写');
    } else {
      _promptCtrl
        ..text = polished
        ..selection = TextSelection.fromPosition(
          TextPosition(offset: polished.length),
        );
      _snack('已填好「语气设定」，可继续修改后保存');
    }
  }

  /// ADR-C132 批3（B 系统档派生）：把系统档语气起点模板填入语气框
  ///（静态 seed 副本，用户可继续改；仅新建态可用）。
  void _deriveFromSystem(String systemId) {
    final template = systemToneTemplateById(systemId);
    if (template == null) return;
    setState(() {
      _promptCtrl
        ..text = template
        ..selection = TextSelection.fromPosition(
          TextPosition(offset: template.length),
        );
    });
    _snack('已填入「${systemToneName(systemId)}」的语气起点，可继续修改');
  }

  /// 试听语气（ADR-C132 批3 · D）：用当前「语气 + 结构化偏好 + 红线」
  /// 生成一段**非诊断内容的口吻示范**。样例只展示不写回（R-009：
  /// 不代写教练对用户的输出、不含诊断结论；是否采用由用户自己决定）。
  Future<void> _audition() async {
    final tone = _promptCtrl.text.trim();
    final constraints = buildStructuredConstraints(_personaPreview());
    if (tone.isEmpty && constraints.isEmpty) {
      _snack('先填个语气或选几项结构化偏好，才能试听');
      return;
    }
    // 免费测试模式检测：未配置 API Key 时无法真调用，提前给引导。
    LlmConfigValues? cfg;
    try {
      cfg = await ref.read(llmConfigResolvedProvider.future);
    } catch (_) {
      _snack('请先在「设置 → API 配置」填好 Key，才能试听');
      return;
    }
    if (!mounted) return;
    if (cfg == null) {
      _snack('请先在「设置 → API 配置」填好 Key，才能试听');
      return;
    }
    setState(() => _isAuditioning = true);
    try {
      final client = ref.read(llmClientProvider);
      // 复用润色链路语义（独立调用，不进诊断/对话主链路）。
      client.markCallContext(
        const LlmCallContext(purpose: LlmCallPurpose.coachPolish),
      );
      final system = buildAuditionSystemPrompt(tone, constraints);
      final result = await client.chatCompletion([
        ChatMessage(role: 'system', content: system),
        const ChatMessage(role: 'user', content: kAuditionSamplePrompt),
      ], maxTokens: 150);
      if (!mounted) return;
      final trimmed = result.trim();
      setState(() {
        _auditionResult = trimmed.isEmpty ? '（未返回内容，请重试）' : trimmed;
      });
    } catch (_) {
      if (!mounted) return;
      _snack(kOperationFailed('试听', next: '或手动填写'));
    } finally {
      if (mounted) setState(() => _isAuditioning = false);
    }
  }

  /// 用当前表单值构造临时人格（仅供结构化约束组装 / 试听，不落库）。
  /// 字段装配下沉到 [buildPreviewPersona]，本方法只回传当前表单取值。
  CoachPersona _personaPreview() => buildPreviewPersona(
    name: _nameCtrl.text.trim(),
    systemPromptFragment: _promptCtrl.text.trim(),
    expressionDensity: _expressionDensity,
    questionPreference: _questionPreference,
    bufferWordPreference: _bufferWord,
    emojiAllowed: _emojiAllowed,
  );

  /// 点角色预设：把预设语气文本填入语气框（覆盖当前内容，不写回）。
  void _applyCharacterPreset(CharacterPresetTemplate t) {
    final text = t.toneText;
    setState(() {
      _promptCtrl
        ..text = text
        ..selection = TextSelection.fromPosition(
          TextPosition(offset: text.length),
        );
    });
    _snack('已填入「${t.displayName}」语气，可继续修改或试听');
  }

  @override
  Widget build(BuildContext context) {
    return CoachPersonaFormView(
      isEdit: _isEdit,
      nameCtrl: _nameCtrl,
      labelCtrl: _labelCtrl,
      promptCtrl: _promptCtrl,
      thresholdCtrl: _thresholdCtrl,
      expressionDensity: _expressionDensity,
      questionPreference: _questionPreference,
      bufferWord: _bufferWord,
      emojiAllowed: _emojiAllowed,
      auditionResult: _auditionResult,
      advancedOpen: _advancedOpen,
      isPolishing: _isPolishing,
      isAuditioning: _isAuditioning,
      onSave: _save,
      onPolish: _polish,
      onAudition: _audition,
      onDeriveFromSystem: _deriveFromSystem,
      onApplyCharacterPreset: _applyCharacterPreset,
      onToggleAdvanced: () => setState(() => _advancedOpen = !_advancedOpen),
      onSelectExpressionDensity: (v) => setState(() => _expressionDensity = v),
      onSelectQuestionPreference: (v) =>
          setState(() => _questionPreference = v),
      onSelectBufferWord: (v) => setState(() => _bufferWord = v),
      onSelectEmoji: (v) => setState(() => _emojiAllowed = v),
    );
  }
}
