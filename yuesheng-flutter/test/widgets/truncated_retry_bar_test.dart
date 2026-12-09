// ─────────────────────────────────────────────────────────────
// TruncatedRetryBar widget 测试（AC2 断流半截行同屏重试入口）
//
// 覆盖：
//   1. onRetry 非 null ⇒ 同屏出现断流文案 + 「重试」按钮，点击回调被调用；
//      按钮触控高度 ≥48dp。
//   2. onRetry 为 null ⇒ 只显示文案，不渲染「重试」按钮（保持既有观感）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/svc_copy.dart';
import 'package:writingcoach/widgets/truncated_retry_bar.dart';

void main() {
  group('TruncatedRetryBar', () {
    testWidgets('onRetry 非 null ⇒ 文案 + 重试按钮同屏；点击回调被调用，高度 ≥48', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TruncatedRetryBar(onRetry: () => tapped++)),
        ),
      );

      expect(find.text(kStreamTruncatedMessage), findsOneWidget);
      final button = tester.widget<TextButton>(find.byType(TextButton));
      expect(find.text(kRetryButtonLabel), findsOneWidget);
      expect(
        tester.getSize(find.byWidget(button)).height,
        greaterThanOrEqualTo(48),
      );

      await tester.tap(find.text(kRetryButtonLabel));
      expect(tapped, 1);
    });

    testWidgets('onRetry 为 null ⇒ 只显示文案，不渲染重试按钮', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: TruncatedRetryBar())),
      );

      expect(find.text(kStreamTruncatedMessage), findsOneWidget);
      expect(find.text(kRetryButtonLabel), findsNothing);
    });
  });
}
