// ─────────────────────────────────────────────────────────────
// DiagnosisScopeSheet — 范围诊断的「范围与开销确认」弹层
//
// 触发条件：`needsScopeConfirm(scope)` 为真（章数 > 3 或字数 > 1.2 万）。
// 舰长 2026-12-27 口径：
//   · 默认范围**不偷偷收窄**（默认就是用户要的整段），收窄必须由用户按一下；
//   · 只报调用次数 / tokens / 耗时区间，**不报金额**（`llm_cost.dart` 裁定）；
//   · 范围是**连续区间**（第 a 章到第 b 章），不做「抽 5 章」这类非连续范围——
//     非连续范围会让「已读 N 章」的分母失去意义。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../services/diagnosis_scope.dart';

/// 确认回调：(起章, 止章)，均为 1 基展示序、含两端。
typedef ScopeConfirmCallback = void Function(int fromNo, int toNo);

class DiagnosisScopeSheet extends StatefulWidget {
  final String manuscriptTitle;
  final List<ScopeChapter> chapters;
  final int initialFrom;
  final int initialTo;
  final ScopeConfirmCallback onConfirm;

  const DiagnosisScopeSheet({
    super.key,
    required this.manuscriptTitle,
    required this.chapters,
    required this.initialFrom,
    required this.initialTo,
    required this.onConfirm,
  });

  @override
  State<DiagnosisScopeSheet> createState() => _DiagnosisScopeSheetState();
}

class _DiagnosisScopeSheetState extends State<DiagnosisScopeSheet> {
  late final TextEditingController _from;
  late final TextEditingController _to;

  @override
  void initState() {
    super.initState();
    _from = TextEditingController(text: '${widget.initialFrom}');
    _to = TextEditingController(text: '${widget.initialTo}');
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  DiagnosisScope? get _scope => resolveScope(
    manuscriptId: widget.manuscriptTitle,
    ordered: widget.chapters,
    fromNo: int.tryParse(_from.text.trim()) ?? -1,
    toNo: int.tryParse(_to.text.trim()) ?? -1,
  );

  void _applyQuick(int from, int to) {
    setState(() {
      _from.text = '$from';
      _to.text = '$to';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final total = widget.chapters.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.xl,
          AppSpacing.md,
          AppSpacing.xl,
          AppSpacing.lg + AppSpacing.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _title(context),
            const SizedBox(height: 6),
            Text(
              '《${widget.manuscriptTitle}》共 $total 章。先选要诊断的范围，'
              '范围越大，调用次数与耗时按章累加。',
              style: TextStyle(
                fontSize: 13,
                color: context.palette.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            _rangeInputs(context, total),
            const SizedBox(height: 12),
            _quickRow(context, total),
            const SizedBox(height: 16),
            _estimateBox(context, scope),
            const SizedBox(height: 20),
            _confirmButton(context, scope),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(40),
                foregroundColor: context.palette.textSecondary,
              ),
              child: const Text('先不诊断', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _title(BuildContext context) => Text(
    '诊断范围',
    textAlign: TextAlign.center,
    style: TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      color: context.palette.textPrimary,
    ),
  );

  Widget _rangeInputs(BuildContext context, int total) => Row(
    children: [
      Expanded(child: _numberField(context, _from, '从第几章', total)),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text('到', style: TextStyle(color: context.palette.textTertiary)),
      ),
      Expanded(child: _numberField(context, _to, '到第几章', total)),
    ],
  );

  Widget _numberField(
    BuildContext context,
    TextEditingController controller,
    String hint,
    int total,
  ) => TextField(
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(
      hintText: hint,
      helperText: '1–$total',
      isDense: true,
      border: const OutlineInputBorder(),
    ),
    style: const TextStyle(fontSize: 15),
  );

  Widget _quickRow(BuildContext context, int total) => Wrap(
    spacing: 8,
    children: [
      _quickChip(context, '前 3 章', () => _applyQuick(1, 3.clamp(1, total))),
      _quickChip(context, '全书', () => _applyQuick(1, total)),
    ],
  );

  Widget _quickChip(BuildContext context, String label, VoidCallback onTap) =>
      ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 13)),
        onPressed: onTap,
        side: BorderSide(color: context.palette.border),
        backgroundColor: Colors.transparent,
      );

  Widget _estimateBox(BuildContext context, DiagnosisScope? scope) {
    if (scope == null) {
      return Text(
        '起止章需在 1–${widget.chapters.length} 之间，且起始不晚于结束。',
        style: const TextStyle(fontSize: 13, color: Color(0xFFC0392B)),
      );
    }
    final est = estimateScope(scope);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.palette.primarySoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            scope.label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: context.palette.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '预计 ${est.label}',
            style: TextStyle(
              fontSize: 13,
              color: context.palette.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '按本机历史调用实测折算，未含你实际签约单价；中途可停，已诊断的章保留。',
            style: TextStyle(fontSize: 11, color: context.palette.textTertiary),
          ),
        ],
      ),
    );
  }

  Widget _confirmButton(BuildContext context, DiagnosisScope? scope) =>
      FilledButton(
        onPressed: scope == null
            ? null
            : () {
                Navigator.of(context).pop();
                widget.onConfirm(scope.fromNo, scope.toNo);
              },
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(46),
          backgroundColor: context.palette.primary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
        ),
        child: Text(
          scope == null ? '范围不合法' : '诊断这 ${scope.chapterCount} 章',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: context.palette.onPrimary,
          ),
        ),
      );
}
