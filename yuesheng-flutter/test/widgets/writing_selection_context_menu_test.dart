// ─────────────────────────────────────────────────────────────
// writing_selection_context_menu 单元测试（2026-11-22）
//
// 判据：新交互「复制/粘贴/引用诊断/存入设定库」统一菜单的纯函数行为——
//   ① 项序 = 裁定白名单序（诊断→复制→粘贴→存入设定库→剪切→分享→全选）；
//   ② 自定义项「引用诊断」始终存在且点击触发回调；
//   ③ 「存入设定库」按回调有无条件渲染；
//   ④ 回调可触发（能变红：若 onPressed 未接线则断言失败）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/features/writing/writing_selection_context_menu.dart';

void main() {
  group('buildSelectionMenuItems 统一选择菜单', () {
    test('项序 = 裁定白名单序（诊断→复制→粘贴→存入设定库→剪切→分享→全选）', () {
      ContextMenuButtonItem sys(ContextMenuButtonType type) =>
          ContextMenuButtonItem(type: type, onPressed: () {});

      final items = buildSelectionMenuItems(
        // 故意乱序喂入：证明实现是「按 type 重排」，不是「原样平铺」。
        systemItems: [
          sys(ContextMenuButtonType.selectAll),
          sys(ContextMenuButtonType.cut),
          sys(ContextMenuButtonType.share),
          sys(ContextMenuButtonType.paste),
          sys(ContextMenuButtonType.copy),
        ],
        onDiagnose: () {},
        onSaveToLibrary: () {},
      );

      expect(
        items.map((i) => i.type).toList(),
        <ContextMenuButtonType>[
          ContextMenuButtonType.custom, // ① 引用诊断
          ContextMenuButtonType.copy, // ②
          ContextMenuButtonType.paste, // ③
          ContextMenuButtonType.custom, // ④ 存入设定库
          ContextMenuButtonType.cut, // ⑤
          ContextMenuButtonType.share, // ⑥
          ContextMenuButtonType.selectAll, // ⑦
        ],
        reason:
            '裁定序：引用诊断必须最前（唯一入口，不许折进 ⋮），'
            '存入设定库夹在粘贴与剪切之间',
      );
      expect(items.first.label, kSelectionMenuDiagnoseLabel);
      expect(items[3].label, kSelectionMenuSaveToLibraryLabel);
    });

    test('「引用诊断」项始终存在，label 正确', () {
      final items = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () {},
      );

      final diagnose = items.where(
        (i) => i.label == kSelectionMenuDiagnoseLabel,
      );
      expect(diagnose, hasLength(1));
      expect(diagnose.single.type, ContextMenuButtonType.custom);
    });

    test('点击「引用诊断」触发 onDiagnose（回调接线可验证）', () {
      var called = 0;
      final items = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () => called++,
      );

      items
          .firstWhere((i) => i.label == kSelectionMenuDiagnoseLabel)
          .onPressed!
          .call();

      expect(called, 1);
    });

    test('onSaveToLibrary 非空 → 渲染「存入设定库」且点击触发', () {
      var saved = 0;
      final items = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () {},
        onSaveToLibrary: () => saved++,
      );

      final save = items.where(
        (i) => i.label == kSelectionMenuSaveToLibraryLabel,
      );
      expect(save, hasLength(1));
      save.single.onPressed!.call();
      expect(saved, 1);
    });

    test('onSaveToLibrary 为 null → 不渲染该项', () {
      final items = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () {},
      );

      expect(
        items.any((i) => i.label == kSelectionMenuSaveToLibraryLabel),
        isFalse,
      );
    });

    // ─────────────────────────────────────────────────────────────
    // 2026-12-02 · T-20261202-01 现象 D 补强（白名单序 / 不丢弃 / 不塞空壳）
    //
    // 本组四条的共同点：把实现改回「`...systemItems` 平铺 + 自定义项排尾」、
    // 或改成「白名单过滤式丢弃」、或「缺哪项就补个空壳」，各自必红（下方逐条写明
    // 是哪条断言先红）。断言里的期望值一律**钉字面量/枚举字面量**，不从被测函数
    // 反推 —— 用 `kSelectionMenuDiagnoseLabel` 生成期望会让「文案漂移」与
    // 「实现没改」同时为真，那是永真断言。
    // ─────────────────────────────────────────────────────────────

    test('「引用诊断」恒为第 0 项（空 / 单项 / 乱序全集 / 全白名单外 四组输入）', () {
      var called = 0;

      ContextMenuButtonItem sys(ContextMenuButtonType type) =>
          ContextMenuButtonItem(type: type, onPressed: () {});

      const inputOrders = <List<ContextMenuButtonType>>[
        <ContextMenuButtonType>[], // 框架什么都没给
        <ContextMenuButtonType>[ContextMenuButtonType.copy], // 单项
        <ContextMenuButtonType>[
          // 乱序全集：若实现是「原样平铺」，首位必然变成 selectAll
          ContextMenuButtonType.selectAll,
          ContextMenuButtonType.cut,
          ContextMenuButtonType.paste,
          ContextMenuButtonType.share,
          ContextMenuButtonType.copy,
        ],
        <ContextMenuButtonType>[
          // 全是白名单外 type：最容易「顺手把自定义项排尾」的输入
          ContextMenuButtonType.lookUp,
          ContextMenuButtonType.delete,
        ],
      ];

      for (final order in inputOrders) {
        final items = buildSelectionMenuItems(
          systemItems: order.map(sys).toList(),
          onDiagnose: () => called++,
        );

        expect(
          items.first.type,
          ContextMenuButtonType.custom,
          reason: '输入 $order：第 0 项必须是自定义项（引用诊断），实得 ${items.first.type}',
        );
        expect(
          items.first.label,
          '引用诊断',
          reason: '输入 $order：第 0 项 label 必须是「引用诊断」（跨实现钉字面量）',
        );
        // 恰好一项：抓「首位放个摆设 + 真诊断项另排一处」
        expect(
          items.where((i) => i.label == '引用诊断'),
          hasLength(1),
          reason: '输入 $order：引用诊断项必须恰好 1 个（不许首位摆设 + 尾部真项并存）',
        );
        // 首位**就是**接线的那一个：抓「首位放个空壳（回调不接线）」
        items.first.onPressed!.call();
      }

      expect(called, inputOrders.length, reason: '首位项的点击必须逐组触发 onDiagnose');
    });

    test('白名单外 type 不丢弃：原序追加在白名单项之后（含外部 custom 项）', () {
      ContextMenuButtonItem sys(ContextMenuButtonType type) =>
          ContextMenuButtonItem(type: type, onPressed: () {});

      final items = buildSelectionMenuItems(
        systemItems: [
          sys(ContextMenuButtonType.liveTextInput),
          sys(ContextMenuButtonType.copy),
          sys(ContextMenuButtonType.searchWeb),
          sys(ContextMenuButtonType.cut),
          sys(ContextMenuButtonType.lookUp),
          sys(ContextMenuButtonType.delete),
          // 框架/系统也可能塞自定义项：同样不得丢
          ContextMenuButtonItem(
            type: ContextMenuButtonType.custom,
            label: '外部自定义',
            onPressed: () {},
          ),
        ],
        onDiagnose: () {},
      );

      expect(items.map((i) => i.type).toList(), <ContextMenuButtonType>[
        ContextMenuButtonType.custom, // ① 引用诊断
        ContextMenuButtonType.copy, // ②
        ContextMenuButtonType.cut, // ③
        // 以下为白名单外项：按原相对顺序追加，一个都不许少
        ContextMenuButtonType.liveTextInput,
        ContextMenuButtonType.searchWeb,
        ContextMenuButtonType.lookUp,
        ContextMenuButtonType.delete,
        ContextMenuButtonType.custom, // 外部自定义项
      ], reason: '白名单内按裁定序重建；白名单外原序追加到末尾且不丢弃');
      expect(items.first.label, '引用诊断', reason: '首位仍是自定义项，文案不得被重建过程改写');
      expect(
        items.last.label,
        '外部自定义',
        reason:
            '白名单外的外部自定义项必须留在末尾且 label 原样保留'
            '（丢弃 ⇒ 末项变成 delete；改写 ⇒ 文案不符）',
      );
      expect(
        items[1].type,
        ContextMenuButtonType.copy,
        reason: '白名单内的项仍从第 1 位起按裁定序填槽（复制紧随诊断）',
      );
    });

    test('同 type 多项不丢：两个 copy 都保留且两个回调都还在', () {
      var first = 0;
      var second = 0;

      final items = buildSelectionMenuItems(
        systemItems: [
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => first++,
          ),
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => second++,
          ),
        ],
        onDiagnose: () {},
      );

      final copies = items
          .where((i) => i.type == ContextMenuButtonType.copy)
          .toList();
      expect(
        copies,
        hasLength(2),
        reason: '同 type 多出的项不许被 take() 吃掉（只剩 1 项即说明剩余项被丢弃）',
      );

      copies[0].onPressed!.call();
      copies[1].onPressed!.call();
      expect(
        [first, second],
        <int>[1, 1],
        reason: '两项的回调都必须独立保留（去重/合并回调会得到 [1,0] 或 [2,0]）',
      );
    });

    test('缺 type 不塞空壳：systemItems 为空 ⇒ 只输出真实自定义项，且无空 label 占位', () {
      final onlyDiagnose = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () {},
      );

      expect(
        onlyDiagnose,
        hasLength(1),
        reason:
            '框架没给系统项时只应有「引用诊断」1 项：'
            '长度 >1 即说明给缺失的 type 补了空壳项（点了没反应的按钮）',
      );
      expect(
        onlyDiagnose.every((i) => (i.label ?? '').isNotEmpty),
        isTrue,
        reason: '不许出现 label 为空的占位项（toolbar 会渲染成一个无文案按钮）',
      );

      final withSave = buildSelectionMenuItems(
        systemItems: const [],
        onDiagnose: () {},
        onSaveToLibrary: () {},
      );

      expect(
        withSave,
        hasLength(2),
        reason: '「存入设定库」是唯一与 systemItems 无关的可选项 ⇒ 空输入下恰好 2 项',
      );
      expect(
        withSave.every((i) => (i.label ?? '').isNotEmpty),
        isTrue,
        reason: '两项自定义都必须带真实文案',
      );
    });
  });

  // ─────────────────────────────────────────────────────────────
  // 批次「粘贴缺陷」必红用例
  //
  // 现状缺陷：粘贴走 inputFormatters ⇒ ①多段文本被自动缩进/加空行，
  // ②CRLF 的 \r 未归一化，③粘贴单个配对符被智能补全右符。
  // 方案：自定义「原样粘贴」入口（绕过 formatters），用纯函数计算插入结果。
  // ─────────────────────────────────────────────────────────────

  group('computePasteInsertion 原样粘贴（保原文）', () {
    test('#paste-1 多段文本：不补缩进、不加空行，CRLF 归一化为 LF', () {
      final r = computePasteInsertion(
        currentText: '',
        selection: const TextSelection.collapsed(offset: 0),
        clipboardText: '第一段。\r\n第二段。\r\n\r\n第三段。',
      );

      // 钉字面量：期望值来自「剪贴板原文 + 换行归一化」，不从被测实现反推
      expect(r.text, '第一段。\n第二段。\n\n第三段。');
      expect(
        r.text.contains('\u3000'),
        isFalse,
        reason: '旧行为：ParagraphFormatFormatter 会给每个换行补全角缩进（本断言必红）',
      );
      expect(
        r.text.contains('\r'),
        isFalse,
        reason: '旧行为：\r 未归一化会作为不可见字符留在正文（本断言必红）',
      );
      expect(r.caret, r.text.length);
    });

    test('#paste-2 粘贴单个配对标点「→ 不自动补右符」', () {
      final r = computePasteInsertion(
        currentText: '',
        selection: const TextSelection.collapsed(offset: 0),
        clipboardText: '「',
      );

      expect(r.text, '「');
      expect(
        r.text.contains('」'),
        isFalse,
        reason: '旧行为：SmartPunctuationFormatter 把粘贴当击键、自动补右符（本断言必红）',
      );
    });

    test('#paste-3 替换选区：插到选区位置，光标落在插入内容之后', () {
      final r = computePasteInsertion(
        currentText: 'abcdef',
        selection: const TextSelection(baseOffset: 2, extentOffset: 4),
        clipboardText: 'XY',
      );

      expect(r.text, 'abXYef');
      expect(r.caret, 4);
    });

    test('#paste-4 孤立 \\r 也归一化为 \\n', () {
      final r = computePasteInsertion(
        currentText: '',
        selection: const TextSelection.collapsed(offset: 0),
        clipboardText: 'a\rb',
      );

      expect(r.text, 'a\nb');
    });
  });

  group('粘贴项接线：onPaste 覆盖系统 pasteText', () {
    test('#paste-wire-1 提供 onPaste ⇒ 粘贴项回调被替换（旧行为直接用系统 pasteText）', () {
      var system = 0;
      var custom = 0;
      final items = buildSelectionMenuItems(
        systemItems: [
          ContextMenuButtonItem(
            type: ContextMenuButtonType.paste,
            label: '粘贴',
            onPressed: () => system++,
          ),
        ],
        onDiagnose: () {},
        onPaste: () => custom++,
      );

      items
          .firstWhere((i) => i.type == ContextMenuButtonType.paste)
          .onPressed!
          .call();

      expect(custom, 1, reason: '自定义原样粘贴入口必须被调用');
      expect(
        system,
        0,
        reason: '旧行为：仍用系统 pasteText（会跑 inputFormatters）（本断言必红）',
      );
    });

    test('#paste-wire-2 未提供 onPaste ⇒ 保留系统粘贴回调（不误伤其它入口）', () {
      var system = 0;
      final items = buildSelectionMenuItems(
        systemItems: [
          ContextMenuButtonItem(
            type: ContextMenuButtonType.paste,
            label: '粘贴',
            onPressed: () => system++,
          ),
        ],
        onDiagnose: () {},
      );

      items
          .firstWhere((i) => i.type == ContextMenuButtonType.paste)
          .onPressed!
          .call();
      expect(system, 1);
    });
  });
}
