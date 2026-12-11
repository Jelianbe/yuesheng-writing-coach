// ─────────────────────────────────────────────────────────────
// SyndromeConfirmationBar — 症候确认栏（对齐 RN DiagnosisConfirmationBar）
//
// 从 diagnosis_card.dart 拆出（C1-4 第 1 批）。
// 状态机：pending → (confirmed | partial | disputed | dismissed)
// 点击后调用 DiagnosisService.confirmDiagnosis/disputeDiagnosis 落库，
// 并立即切换本地状态展示（即时反馈）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_theme.dart';
import '../config/app_palette.dart';
import '../config/teaching_labels.dart';
import '../config/svc_copy.dart';
import '../theme/app_typography.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/session_repository.dart';
import '../providers/app_providers.dart';
import '../providers/session_providers.dart';
import '../providers/chat_store.dart';
import '../services/decode_guard.dart';
import '../services/message_card_service.dart';
import '../types/teaching_types.dart';

class SyndromeConfirmationBar extends ConsumerStatefulWidget {
  final DiagnosisSyndromeCard syndrome;
  final String sessionId;

  const SyndromeConfirmationBar({
    super.key,
    required this.syndrome,
    required this.sessionId,
  });

  @override
  ConsumerState<SyndromeConfirmationBar> createState() =>
      SyndromeConfirmationBarState();
}

class SyndromeConfirmationBarState
    extends ConsumerState<SyndromeConfirmationBar> {
  /// 当前确认状态（本地内存态；落库到 active_problems）
  String _status = 'pending';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _hydrateStatusFromDb();
  }

  /// 交互批 #8：从 active_problems.confirmation_status **回灌裁决态**。
  /// 缺陷本体 = `_status` 硬编码 pending、重建后已裁决的症候会再次提问并允许
  /// 重复裁决；重复质疑累积 `shouldUnlockSyndrome` 的「≥2 质疑」计数 ⇒ 是
  /// 教学状态机的数据污染，不只是 UX。
  /// 已知近似：「部分认同」落库同为 'confirmed'（区分仅存于留痕字段 level）
  /// ⇒ 重进后 partial 显示为「已认同」——比重新提问诚实，登记为边界。
  Future<void> _hydrateStatusFromDb() async {
    try {
      final problems = await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).listActiveProblems(widget.sessionId);
      // 查询期间用户已点击 ⇒ 以本次真实操作优先，不回收
      if (!mounted || _status != 'pending') return;
      final dbStatus = problems
          .where((p) => p.syndromeId == widget.syndrome.syndromeId)
          .firstOrNull
          ?.confirmationStatus;
      final mapped = switch (dbStatus) {
        'confirmed' => 'confirmed',
        'rejected' => 'disputed',
        _ => null, // suspected / ignored / 无行 ⇒ 维持 pending，照常提问
      };
      if (mapped != null) setState(() => _status = mapped);
    } catch (e, st) {
      // hydrate 失败 = 退回旧行为（多问一次，不崩不猜）——留痕可追溯
      logSilentDegrade(
        operation: 'hydrateConfirmationStatus',
        error: e,
        stack: st,
      );
    }
  }

  /// 失败反馈单一出口（R-019 真分解：确认/质疑/插入三路降级共用）。
  /// 纪律 = NN/g「点了就要被告知为什么没成」+ 文案必须与「状态未切换、可重试」
  /// 的真实行为一致，不制造「已生效」假象。
  void _showFailureSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirm(String level) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final service = ref.read(diagnosisServiceProvider);
    try {
      await service.confirmDiagnosis(
        widget.sessionId,
        widget.syndrome.syndromeId,
        widget.syndrome.name,
        Severity.fromString(widget.syndrome.severity) ?? Severity.l1,
        level: level,
      );
      if (mounted) setState(() => _status = level);
      // B1：部分认同 → 插入 PartialAgreementCard（反馈表单），让学员补充具体差异。
      // 按钮点击后即切到 _buildStatus，仅能触发一次，无需去重。
      if (level == 'partial' && mounted) {
        try {
          await insertPartialAgreementCard(
            SessionRepository(ref.read(appDatabaseProvider)),
            widget.sessionId,
            widget.syndrome.syndromeId,
            widget.syndrome.name,
            widget.syndrome.severity,
          );
          final messages = await SessionRepository(
            ref.read(appDatabaseProvider),
          ).listMessages(widget.sessionId);
          ref.read(chatStoreProvider.notifier).setMessages(messages);
        } catch (e, st) {
          // 部分认同卡片插入失败**不阻断确认主流程**（确认本身已落库成功）——
          // 但必须留痕 + 告知用户降级去向（否则「部分认同」看起来像只生效了一半）。
          logSilentDegrade(
            operation: 'insertPartialAgreementCard',
            error: e,
            stack: st,
          );
          _showFailureSnack('部分认同已记录；反馈卡片暂不可用，可在对话中直接补充差异');
        }
      }
    } catch (e, st) {
      // 落库失败不切换状态（保持 pending，可重试）。R-028：静默降级必须留痕；
      // NN/g《Disabled/失败》判据：用户点了就要告诉他为什么没成——否则与「死按钮」不可分。
      logSilentDegrade(operation: 'confirmDiagnosis', error: e, stack: st);
      _showFailureSnack(kOperationFailed('确认'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// 质疑前置（2026-09-29 反馈修复）：必须先说明"哪里不对"再提交异议。
  /// 裸"有异议"一键即拒会被想逃训练的学员滥用，绕开结构层诊断；
  /// 要求补充信息能逼出具体判断，也留痕。
  Future<void> _dispute() async {
    if (_submitting) return;
    final reason = await _showDisputeReasonDialog();
    if (reason == null || reason.trim().isEmpty) return; // 取消或不填 ⇒ 不提交
    // P0-3：最小长度校验——「不对」二字即过等于没填，逼不出具体判断也无留痕价值。
    if (reason.trim().length < 5) {
      _showFailureSnack('请写具体一些（至少 5 个字），说明哪里不对');
      return;
    }
    await _commitDispute(reason.trim());
  }

  Future<String?> _showDisputeReasonDialog() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('提交异议'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '说明你觉得哪里不对（具体到哪一句 / 哪个判断）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('提交异议'),
          ),
        ],
      ),
    );
  }

  Future<void> _commitDispute(String reason) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final service = ref.read(diagnosisServiceProvider);
    try {
      await service.disputeDiagnosis(
        widget.sessionId,
        widget.syndrome.syndromeId,
        widget.syndrome.name,
        reason: reason,
      );
      if (mounted) setState(() => _status = 'disputed');
    } catch (e, st) {
      // 质疑落库失败保持 pending（可重试）——留痕 + 用户可见失败反馈（同确认栏判据）。
      logSilentDegrade(operation: 'disputeDiagnosis', error: e, stack: st);
      _showFailureSnack(kOperationFailed('提交异议'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// P1-1：二次确认弹窗——明示永久静音语义 + 恢复路径（成长页）。
  /// 此前是零理由一键暗门，现加确认；定位为「类型声明」操作，不需要理由。
  Future<bool> _confirmDismissForever() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('永久静音此问题？'),
        content: const Text(
          '将不再主动报这个问题（跨会话生效）。\n'
          '这是你的写作类型声明，不需要写理由。\n'
          '以后想恢复，可在「成长」页重新开启。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('以后都别报'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// 诊断编辑器：「不适用，以后别报」——把症候 ID 写入全局 disabledIds，
  /// 同时把当前这条标 disputed。用户不是惩罚症候，是声明自己的写作类型。
  Future<void> _dismissForever() async {
    if (_submitting) return;
    final confirmed = await _confirmDismissForever();
    if (!confirmed) return;
    setState(() => _submitting = true);
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      final prefs = await repo.getDiagnosisPrefs() ?? DiagnosisPrefs();
      final updated = prefs.copyWith(
        disabledIds: {...prefs.disabledIds, widget.syndrome.syndromeId},
      );
      await repo.setDiagnosisPrefs(updated);
      // 同时把当前这条标 disputed（别留在 active_problems）
      await ref
          .read(diagnosisServiceProvider)
          .disputeDiagnosis(
            widget.sessionId,
            widget.syndrome.syndromeId,
            widget.syndrome.name,
          );
      if (mounted) setState(() => _status = 'dismissed');
    } catch (e, st) {
      logSilentDegrade(
        operation: 'dismissSyndromeForever',
        error: e,
        stack: st,
      );
      _showFailureSnack(kOperationFailed('操作'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.palette.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: _status == 'pending' ? _buildPending() : _buildStatus(),
    );
  }

  /// pending：提问 + 三个操作按钮
  Widget _buildPending() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          kConfirmationBarText['pending']![0],
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: context.palette.textDeep),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildActionButton(
              label: '认同',
              bg: context.palette.primary,
              fg: context.palette.onPrimary,
              onTap: () => _confirm('confirmed'),
            ),
            const SizedBox(width: 8),
            _buildActionButton(
              label: '部分认同',
              bg: context.palette.background,
              fg: context.palette.l2Text,
              border: context.palette.l2,
              onTap: () => _confirm('partial'),
            ),
            const SizedBox(width: 8),
            _buildActionButton(
              label: '不认同',
              bg: context.palette.background,
              fg: context.palette.l3Text,
              border: context.palette.l3,
              onTap: _dispute,
            ),
          ],
        ),
        const SizedBox(height: 4),
        _buildDismissLink(),
      ],
    );
  }

  Widget _buildDismissLink() {
    return TextButton(
      onPressed: _submitting ? null : _dismissForever,
      style: TextButton.styleFrom(
        foregroundColor: context.palette.l3Text,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: const Text('这个问题不适用我，以后别报', style: TextStyle(fontSize: 12)),
    );
  }

  Widget _buildActionButton({
    required String label,
    required Color bg,
    required Color fg,
    Color? border,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: _submitting ? null : onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          side: border != null ? BorderSide(color: border) : null,
          minimumSize: const Size(70, 36),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: _submitting && label == '认同'
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.palette.onPrimary,
                ),
              )
            : Text(label),
      ),
    );
  }

  /// 已确认/质疑：状态行 + 提示文案。
  /// 文案真源：config/teaching_labels.dart 的 kConfirmationBarText（治 §4-194）。
  /// ★ disputed（异议）与 dismissed（永久静音/不适用）两态分治：
  ///   disputed 仅「已记录异议」，绝不出现「不适用」；「不适用」语义只归 dismissed。
  (IconData, String, String, Color) _statusDisplay() {
    final icon = switch (_status) {
      'confirmed' => Icons.check_circle_outline,
      'partial' => Icons.change_circle_outlined,
      'disputed' => Icons.cancel_outlined,
      'dismissed' => Icons.do_not_disturb_on_outlined,
      _ => Icons.help_outline,
    };
    final color = switch (_status) {
      'confirmed' => context.palette.primary,
      'partial' => context.palette.l2Text,
      'disputed' => context.palette.l3Text,
      'dismissed' => context.palette.l3Text,
      _ => context.palette.textSecondary,
    };
    final pair = kConfirmationBarText[_status] ?? const ['', ''];
    final statusText = pair.first;
    final hint = pair.length > 1
        ? pair[1].replaceAll('{name}', widget.syndrome.name)
        : '';
    return (icon, statusText, hint, color);
  }

  Widget _buildStatus() {
    final (icon, statusText, hint, color) = _statusDisplay();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Text(
              statusText,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(hint, textAlign: TextAlign.center, style: context.text.caption),
      ],
    );
  }
}
