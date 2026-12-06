// ─────────────────────────────────────────────────────────────
// writing_selection_context_menu — 写作页统一的文本选择工具栏（2026-11-22）
//
// 背景（用户反馈）：旧实现里系统 cut/copy/share 菜单与自定义「诊断这段文字」
// overlay 并存（多选弹窗），且 overlay 位置在选区变化时算一次、键盘弹起不重算
// → 被软键盘遮挡。
//
// 新方案：用 Flutter 官方 `TextField.contextMenuBuilder` 完全接管选择菜单——
//   · 系统动作（复制/粘贴/剪切/分享/全选）用 `state.contextMenuButtonItems`
//     （官方实现，零行为风险，跨 Android/iOS 自适应）；
//   · 项序＝「一级优先序」，全宽度共用一套（2026-12-02 主理人裁定，
//     T-20261202-01 现象 D）：引用诊断 → 复制 → 粘贴 → 存入设定库 → 剪切 →
//     分享 → 全选。窄屏不做第二套序，靠框架「尾部先溢出」自然降级进 ⋮；
//   · toolbar 由 `AdaptiveTextSelectionToolbar` 用 `state.contextMenuAnchors`
//     自动锚定在选区附近并随键盘避让 ⇒ 遮挡问题由框架层解决，不再手写定位。
//
// 纯函数模块：两条 TextField 路径（分块编辑器 flag 开 / 单字段回退）共用同一
// builder，行为一致；不依赖任何 provider / 平台通道，可直接单测。
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 菜单项标签（供测试与代码共同引用，避免字串漂移）。
const String kSelectionMenuDiagnoseLabel = '引用诊断';
const String kSelectionMenuSaveToLibraryLabel = '存入设定库';

/// 剪贴板换行归一化：`\r\n` / 孤立 `\r` → `\n`。
///
/// Windows / 部分外部应用复制来的文本用 CRLF；编辑器分段只认 `\n`，
/// 不归一化会把不可见的 `\r` 留在正文里。
String normalizeClipboardNewlines(String raw) =>
    raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// 「原样粘贴」结果：粘贴后的整篇文本 + 新光标位置。
typedef PasteInsertion = ({String text, int caret});

/// 计算原样粘贴后的文本与光标（**纯函数**，可单测）。
///
/// 语义：把剪贴板文本（仅归一化换行）整段替换当前选区 —— **不做**任何
/// 段落缩进 / 段间空行 / 智能配对符补全。这些是「击键」行为，粘贴必须保原文。
PasteInsertion computePasteInsertion({
  required String currentText,
  required TextSelection selection,
  required String clipboardText,
}) {
  final normalized = normalizeClipboardNewlines(clipboardText);
  final sel = selection.isValid
      ? selection
      : TextSelection.collapsed(offset: currentText.length);
  final start = sel.start;
  final end = sel.end;
  final text = currentText.replaceRange(start, end, normalized);
  return (text: text, caret: start + normalized.length);
}

/// 构造选择菜单的按钮项列表（纯函数，可直接单测）。
///
/// **项序即合约**（2026-12-02 主理人裁定）：
///
/// ```
/// 引用诊断 → 复制 → 粘贴 → 存入设定库 → 剪切 → 分享 → 全选 →（其余系统项，原序）
/// ```
///
/// 五条规则：
/// 1. 按 `ContextMenuButtonType` 白名单**重建**，不再 `...systemItems` 平铺
///    ⇒ 系统项给什么顺序，输出都恒定；
/// 2. `systemItems` 里缺哪个 type 就跳过哪个（**不塞空壳项**）；
/// 3. 白名单外 / 同 type 多出的项**追加到末尾并保持原相对顺序**，不丢弃；
/// 4. 「引用诊断」永远第一：它是唯一入口，且 ⋮ 面板有 rebuild 重置缺陷，
///    任何宽度都不许被折进去；
/// 5. 「存入设定库」由 [onSaveToLibrary] 有无决定渲不渲，位置固定在粘贴与剪切之间
///    —— 两项自定义不是简单前后夹，而是分槽插入。
///
/// [systemItems] 来自 `EditableTextState.contextMenuButtonItems`；
/// [onDiagnose] 为「引用诊断」回调。
/// [onPaste] 非空时替换系统粘贴回调（原样粘贴入口，绕过 inputFormatters）。
List<ContextMenuButtonItem> buildSelectionMenuItems({
  required Iterable<ContextMenuButtonItem> systemItems,
  required VoidCallback onDiagnose,
  VoidCallback? onSaveToLibrary,
  VoidCallback? onPaste,
}) {
  // 保序副本：按 type 取走一个就从池里删一个；取不到返回 null ⇒ 该 type 本轮不渲染。
  final pool = systemItems.toList();
  ContextMenuButtonItem? take(ContextMenuButtonType type) {
    final index = pool.indexWhere((item) => item.type == type);
    return index < 0 ? null : pool.removeAt(index);
  }

  // 粘贴项：保留系统给的 label/tooltip（本地化），但把回调换成原样粘贴入口。
  final systemPaste = take(ContextMenuButtonType.paste);
  final paste = systemPaste == null
      ? null
      : onPaste == null
      ? systemPaste
      : systemPaste.copyWith(onPressed: onPaste);

  return <ContextMenuButtonItem>[
    _customItem(kSelectionMenuDiagnoseLabel, onDiagnose),
    ?take(ContextMenuButtonType.copy),
    ?paste,
    if (onSaveToLibrary != null)
      _customItem(kSelectionMenuSaveToLibraryLabel, onSaveToLibrary),
    ?take(ContextMenuButtonType.cut),
    ?take(ContextMenuButtonType.share),
    ?take(ContextMenuButtonType.selectAll),
    ...pool,
  ];
}

/// 自定义项构造：两项共用，`label` 是唯一区分，`type` 恒 `custom`。
ContextMenuButtonItem _customItem(String label, VoidCallback onPressed) {
  return ContextMenuButtonItem(
    type: ContextMenuButtonType.custom,
    label: label,
    onPressed: onPressed,
  );
}

/// 构建写作页统一选择菜单 builder。
///
/// [onDiagnose] 点击「引用诊断」时回调（宿主读 selectedText 注入诊断面板）。
/// [onSaveToLibrary] 点击「存入设定库」时回调；null 时不渲染该项。
EditableTextContextMenuBuilder buildWritingContextMenu({
  required VoidCallback onDiagnose,
  VoidCallback? onSaveToLibrary,

  /// 原样粘贴回调：经 [computePasteInsertion] 计算后回传整篇新文本，
  /// 供宿主同步 store / 触发自动保存。为 null 时退化为系统默认粘贴。
  ValueChanged<String>? onPaste,
}) {
  return (BuildContext context, EditableTextState editableTextState) {
    Future<void> handlePaste() async {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = data?.text ?? '';
      if (raw.isEmpty) return;
      final controller = editableTextState.widget.controller;
      final result = computePasteInsertion(
        currentText: controller.text,
        selection: controller.selection,
        clipboardText: raw,
      );
      // ★ 直接写 controller.value ⇒ **绕过 inputFormatters**：
      //   粘贴不再触发自动首行缩进 / 段间空行 / 智能配对符补全，保住原文。
      controller.value = TextEditingValue(
        text: result.text,
        selection: TextSelection.collapsed(offset: result.caret),
      );
      // 程序化写 controller 不触发 onChanged ⇒ 手动同步 store / 自动保存
      onPaste?.call(result.text);
    }

    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: buildSelectionMenuItems(
        systemItems: editableTextState.contextMenuButtonItems,
        onDiagnose: onDiagnose,
        onSaveToLibrary: onSaveToLibrary,
        onPaste: onPaste == null ? null : () => unawaited(handlePaste()),
      ),
    );
  };
}
