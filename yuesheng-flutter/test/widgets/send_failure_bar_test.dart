// ─────────────────────────────────────────────────────────────
// SendFailureBar widget 测试 — 发送失败瞬时错误条（聊天面 / 写作面板共用）
//
// 真源：`.ai/team/runs/2026-12-08-卡B-诊断失败态设计规格.md` §3.2 / §3.3
// 覆盖：
//   1. debug 形态上屏原始异常；release 按原因码映射中文短语（机器码不上屏）
//   2. release 无原因码 → 发送兜底句，原始异常不上屏
//   3. 驻留 AppMotion.durationErrorBarDwell 后自动消失
//   4. 手动关闭触发 onDismiss；关闭按钮命中区 ≥ 48dp
//   5. onRetry 非空渲染「重试」，点击走重试并清错；null 不渲染重试按钮
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/config/app_motion.dart';
import 'package:writingcoach/widgets/send_failure_bar.dart';

void main() {
  /// 宿主：持有显隐态，onDismiss 触发后撤条（对齐两处调用点的清错链路）。
  Widget buildHost({
    required String debugError,
    String? reason,
    VoidCallback? onRetry,
    required VoidCallback onDismiss,
    bool debugShowRawError = kDebugMode,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: _BarHost(
          debugError: debugError,
          reason: reason,
          onRetry: onRetry,
          onDismiss: onDismiss,
          debugShowRawError: debugShowRawError,
        ),
      ),
    );
  }

  testWidgets('debug：原始异常上屏，短语不替代', (tester) async {
    await tester.pumpWidget(
      buildHost(
        debugError: 'SqliteException: no such table: messages',
        reason: 'storage_failed',
        debugShowRawError: true,
        onDismiss: () {},
      ),
    );

    expect(
      find.text('SqliteException: no such table: messages'),
      findsOneWidget,
    );
    expect(find.text('数据保存失败'), findsNothing);
  });

  testWidgets('release 有原因码：中文短语上屏，机器码不上屏', (tester) async {
    await tester.pumpWidget(
      buildHost(
        debugError: 'raw parse boom',
        reason: 'parse_failed',
        debugShowRawError: false,
        onDismiss: () {},
      ),
    );

    expect(find.text('诊断解析失败'), findsOneWidget);
    expect(find.text('parse_failed'), findsNothing);
    expect(find.text('raw parse boom'), findsNothing);
  });

  testWidgets('release 无原因码：发送兜底句，原始异常不上屏', (tester) async {
    await tester.pumpWidget(
      buildHost(
        debugError: 'raw boom',
        reason: null,
        debugShowRawError: false,
        onDismiss: () {},
      ),
    );

    expect(find.textContaining('发送失败'), findsOneWidget);
    expect(find.text('raw boom'), findsNothing);
  });

  testWidgets('驻留 4s 后自动消失（timer 走 AppMotion.durationErrorBarDwell）', (
    tester,
  ) async {
    await tester.pumpWidget(
      buildHost(debugError: 'raw boom', reason: null, onDismiss: () {}),
    );

    expect(find.byType(SendFailureBar), findsOneWidget);

    await tester.pump(AppMotion.durationErrorBarDwell);
    await tester.pump();

    expect(find.byType(SendFailureBar), findsNothing);
  });

  testWidgets('手动关闭触发 onDismiss 并撤条', (tester) async {
    var dismissed = false;
    await tester.pumpWidget(
      buildHost(
        debugError: 'raw boom',
        reason: null,
        onDismiss: () => dismissed = true,
      ),
    );

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(dismissed, isTrue);
    expect(find.byType(SendFailureBar), findsNothing);
  });

  testWidgets('关闭按钮命中区 ≥ 48dp', (tester) async {
    await tester.pumpWidget(
      buildHost(debugError: 'raw boom', reason: null, onDismiss: () {}),
    );

    final close = tester.widget<IconButton>(find.byType(IconButton));
    expect(
      tester.getSize(find.byWidget(close)).height,
      greaterThanOrEqualTo(48),
    );
  });

  testWidgets('onRetry 非空：渲染「重试」，点击走重试并清错', (tester) async {
    var retried = false;
    var dismissed = false;
    await tester.pumpWidget(
      buildHost(
        debugError: 'raw boom',
        reason: 'llm_call_failed',
        onRetry: () => retried = true,
        onDismiss: () => dismissed = true,
      ),
    );

    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();

    expect(retried, isTrue);
    expect(dismissed, isTrue);
    expect(find.byType(SendFailureBar), findsNothing);
  });

  testWidgets('onRetry 为 null：不渲染「重试」按钮', (tester) async {
    await tester.pumpWidget(
      buildHost(
        debugError: 'raw boom',
        reason: null,
        onRetry: null,
        onDismiss: () {},
      ),
    );

    expect(find.text('重试'), findsNothing);
  });
}

/// 测试宿主：内部显隐态随 onDismiss 后撤条。
class _BarHost extends StatefulWidget {
  final String debugError;
  final String? reason;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;
  final bool debugShowRawError;

  const _BarHost({
    required this.debugError,
    required this.reason,
    required this.onRetry,
    required this.onDismiss,
    required this.debugShowRawError,
  });

  @override
  State<_BarHost> createState() => _BarHostState();
}

class _BarHostState extends State<_BarHost> {
  var _show = true;

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    return SendFailureBar(
      debugError: widget.debugError,
      reason: widget.reason,
      onRetry: widget.onRetry,
      debugShowRawError: widget.debugShowRawError,
      onDismiss: () {
        setState(() => _show = false);
        widget.onDismiss();
      },
    );
  }
}
