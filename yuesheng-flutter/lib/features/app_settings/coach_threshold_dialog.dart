// ─────────────────────────────────────────────────────────────
// coach_threshold_dialog — 系统预设阈值编辑对话框（纯视图层）
//
// C1-3 第 2 批（动作层解耦）：本文件只做阈值对话框 Widget 组装，不含
// setState 之外的状态编排、仓储读写、revision 递增或 LLM 调用；写库与
// 通知已打开会话的编排留在 coach_selector_card.dart 的调用方。
//
// R-019 拆出理由（2026-10-04 起）：输入校验（`< 1` 视为无效并静默取消）与
// 「写库后必须递增 revision」是两件不同的事——前者属 UI、后者在调用方。
// 合在一起会让调用方越过 50 行函数上限。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';

/// 系统预设「症候直接说明阈值」编辑对话框。
///
/// 输入校验在本类内：解析失败或 < 1 视为无效，直接关闭（不写入）；
/// 有效阈值经 `Navigator.pop` 回传给调用方，持久化与 revision 递增由调用方编排。
class ThresholdEditDialog extends StatefulWidget {
  const ThresholdEditDialog({
    super.key,
    required this.personaName,
    required this.current,
  });

  final String personaName;
  final int current;

  @override
  State<ThresholdEditDialog> createState() => _ThresholdEditDialogState();
}

class _ThresholdEditDialogState extends State<ThresholdEditDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.current.toString(),
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// 「保存」：解析失败或 < 1 视为无效，直接关闭（不写入）。
  void _submit() {
    final v = int.tryParse(_ctrl.text.trim());
    Navigator.of(context).pop((v == null || v < 1) ? null : v);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('${widget.personaName} · 症候直接说明阈值'),
      content: TextField(
        controller: _ctrl,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: '症候数超过该值时，当轮直接逐条说明全部症候',
          helperText: '默认 5，填 1 及以上',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
