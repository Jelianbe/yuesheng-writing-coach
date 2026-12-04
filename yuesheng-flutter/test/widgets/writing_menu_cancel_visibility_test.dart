// ─────────────────────────────────────────────────────────────
// writing_menu_cancel_visibility_test — 写作菜单「取消」入口可见性
//
// 守 T-20261204-06 甲案（取消移出滚动区、做固定段）。三层判据：
//   L-A 几何：切到「教学」后，「取消」文字完整落在 sheet 容器内
//   L-B 结构：取消**不在**滚动子树里（甲之后唯一还带牙的判据）
//   L-C 通路：点取消 → sheet 关闭，且不触发任何菜单回调
//
// ★ harness 与生产接线逐参数对表（本文件的命门）：
//   `writing_page_menu_actions.dart` 恒传 `onOpenSubplots: () => openSubplots(host)`
//   ⇒ 生产树「教学」是 7 项。旧 harness 漏传该参数 ⇒ 测试树停在 6 项，判据恒绿
//   （这正是本缺陷长期不被发现的原因）。故本文件对两种接线都跑：
//   `非空` 是生产形态，`null` 只作「与 n 无关」的归因对照。
//
// ★ L-A 为何用文字底而不是行顶：行顶可见 ≠ 文字可见。412×915 上改前 rowOver
//   35.15 < 48，行顶露着，但「取消」三个字一个字看不见。文字底越界才是真缺陷。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/features/writing/writing_menu_body.dart';
import 'package:writingcoach/features/writing/writing_menu_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sizes = <String, Size>{
    '393x851': Size(393, 851),
    '360x800': Size(360, 800),
    '412x915': Size(412, 915),
  };

  Future<void> openTeaching(
    WidgetTester tester,
    Size size, {
    required bool withSubplots,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => WritingMenuSheet.show(
                  context,
                  lastSavedAt: null,
                  initialHeight: 0.55,
                  onDiagnose: () {},
                  onOpenSubplots: withSubplots ? () {} : null,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('教学').first);
    await tester.pumpAndSettle();
  }

  for (final entry in sizes.entries) {
    for (final withSubplots in <bool>[true, false]) {
      final wiring = withSubplots ? '生产接线(n=7)' : '对照(n=6)';
      testWidgets('${entry.key} · 教学 · $wiring：取消完整可见且不在滚动子树', (tester) async {
        await openTeaching(tester, entry.value, withSubplots: withSubplots);

        // L-A：文字底不得越过容器底（行顶可见不算数）
        final body = tester.getRect(find.byType(WritingMenuBody));
        final cancel = tester.getRect(find.text('取消'));
        expect(
          cancel.bottom,
          lessThanOrEqualTo(body.bottom),
          reason:
              '取消文字底超出 sheet 容器底 '
              '${(cancel.bottom - body.bottom).toStringAsFixed(2)}dp'
              '（容器底 ${body.bottom.toStringAsFixed(2)} / 文字底 '
              '${cancel.bottom.toStringAsFixed(2)}）',
        );

        // L-B：取消不在滚动子树里 —— 与 n、屏高都无关
        expect(
          find.descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.text('取消'),
          ),
          findsNothing,
          reason: '取消仍在滚动子树里 ⇒ 它的可见性重新由 48n 与视口决定，回到原缺陷',
        );
      });
    }
  }

  testWidgets('L-C 点取消 → sheet 关闭且不触发菜单回调', (tester) async {
    var diagnosed = 0;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(393, 851);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => WritingMenuSheet.show(
                  context,
                  lastSavedAt: null,
                  initialHeight: 0.55,
                  onDiagnose: () => diagnosed++,
                  onOpenSubplots: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 取消固定在首屏，无需滚动即可点到（改前 851 上需滚 82.35 才够得着）
    expect(find.text('取消'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('取消'), findsNothing, reason: '点取消后 sheet 应已关闭');
    expect(diagnosed, 0, reason: '取消不得触发任何菜单回调');
  });
}
