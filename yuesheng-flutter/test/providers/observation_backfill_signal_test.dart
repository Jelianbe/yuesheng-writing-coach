// ─────────────────────────────────────────────────────────────
// observation_backfill_signal_test — T-20261224-01 信号件
//
// 覆盖：
//  1. 默认 null；置脏后可读回 record。
//  2. 二次置脏更新 record（messageId/sessionId/时间戳）。
//  3. 去重窗口常量落在 300–500ms 区间（AC2 防抖口径）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/providers/observation_backfill_signal.dart';

void main() {
  test('默认 null；置脏后可读回 record', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(observationBackfillSignalProvider), isNull);

    container.read(observationBackfillSignalProvider.notifier).state =
        observationBackfillRecord(messageId: 'summary-1', sessionId: 's-1');

    final record = container.read(observationBackfillSignalProvider);
    expect(record, isNotNull);
    expect(record!.messageId, 'summary-1');
    expect(record.sessionId, 's-1');
  });

  test('二次置脏更新 record 为最新一行', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(observationBackfillSignalProvider.notifier).state =
        observationBackfillRecord(messageId: 'summary-1', sessionId: 's-1');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    container.read(observationBackfillSignalProvider.notifier).state =
        observationBackfillRecord(messageId: 'summary-2', sessionId: 's-1');

    final record = container.read(observationBackfillSignalProvider);
    expect(record!.messageId, 'summary-2');
    expect(record.issuedAtMs, greaterThan(0));
  });

  test('去重窗口常量落在 300–500ms 区间', () {
    expect(
      kObservationBackfillCoalesceWindow.inMilliseconds,
      greaterThanOrEqualTo(300),
    );
    expect(
      kObservationBackfillCoalesceWindow.inMilliseconds,
      lessThanOrEqualTo(500),
    );
  });
}
