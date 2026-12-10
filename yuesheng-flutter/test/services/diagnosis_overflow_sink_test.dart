// ─────────────────────────────────────────────────────────────
// diagnosis_overflow_sink_test — T-20261210-06 AC1/AC2 落点回归钉
//
// 卡面红因：「上限生效了，但溢出这件事没有任何持久化/日志落点」
//   ⇒ 溢出只活在内存 `ConvergenceReport.overflow` + release 不可见的 debugPrint。
//
// 本用例钉三件事（每一条都能变红）：
//   1. AC1 溢出可读：超上限载荷后 `error_logs` 出现 `event=diagnosis_overflow`
//      行，含 cap / rawCount / dedupedCount / displayedCount / overflowIds，
//      且 `overflowIds` 与载荷差集一致。
//   2. AC2 不靠 debugPrint：把 `debugPrint` 换成空实现再跑，行**仍然**写进库。
//   3. 零溢出 / 未注入 sink 时**不写库**（不制造每轮一行的噪声）。
//
// 注意：`setDiagnosisOverflowSink` 是进程级全局，tearDown 必须清回 null。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/services/merge_convergence.dart';
import 'package:writingcoach/types/teaching_types.dart';

Syndrome _s(String id) => Syndrome(
  syndromeId: id,
  name: 'n-$id',
  severity: Severity.l2,
  evidence: ['e-$id'],
  explanation: 'x-$id',
);

/// 8 条互不相交的症候（同 id 证据不交 ⇒ 去重不合并，稳定留 8 条）。
List<Syndrome> _eightDistinct() => [for (var i = 1; i <= 8; i++) _s('P00$i')];

/// 与生产装配同形的落点（字段名逐字照 `session_providers.dart`）。
Future<void> Function(ConvergenceReport) _wireSink(
  AppDatabase db, {
  required void Function(Future<String> pending) capture,
}) {
  final repo = ErrorLogRepository(db);
  return (ConvergenceReport report) async {
    final pending = repo.insertErrorLog(
      level: 'warn',
      category: 'general',
      message:
          'merge 收敛溢出 ${report.overflow.length} 条'
          '（上限 $kMergeDisplayCap / 收到 ${report.rawCount}）',
      context: {
        'event': 'diagnosis_overflow',
        'cap': kMergeDisplayCap,
        'rawCount': report.rawCount,
        'dedupedCount': report.dedupedCount,
        'displayedCount': report.displayedCount,
        'overflowCount': report.overflow.length,
        'overflowIds': report.overflow
            .map((s) => s.syndromeId)
            .toList(growable: false),
      },
    );
    capture(pending);
  };
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    setDiagnosisOverflowSink(null);
    await db.close();
  });

  Future<List<Map<String, dynamic>>> readOverflowRows() async {
    final rows = await (db.select(
      db.errorLogs,
    )..where((t) => t.category.equals('general'))).get();
    return rows
        .map(
          (r) => <String, dynamic>{
            'level': r.level,
            'category': r.category,
            'message': r.message,
            'context': r.context == null
                ? null
                : jsonDecode(r.context!) as Map<String, dynamic>,
          },
        )
        .toList();
  }

  test(
    'AC1 溢出可读：8 条载荷 ⇒ error_logs 出现 diagnosis_overflow 行且 id 差集一致',
    () async {
      final payload = _eightDistinct();
      final pending = <Future<String>>[];
      final sink = _wireSink(db, capture: pending.add);
      setDiagnosisOverflowSink((report) => unawaited(sink(report)));

      final (:displayed, :report) = mergeOutputConvergence(payload);
      for (final f in pending) {
        await f;
      }

      expect(displayed.length, kMergeDisplayCap, reason: '上限 5 条不变');
      expect(report.overflow.length, 3, reason: '溢出 3 条');

      final rows = await readOverflowRows();
      expect(rows.length, 1, reason: '一次溢出只落一行，不重复写');
      final ctx = rows.single['context'] as Map<String, dynamic>;
      expect(ctx['event'], 'diagnosis_overflow');
      expect(ctx['cap'], kMergeDisplayCap);
      expect(ctx['rawCount'], 8);
      expect(ctx['displayedCount'], 5);
      expect(ctx['overflowCount'], 3);
      final ids = (ctx['overflowIds'] as List).cast<String>().toSet();
      final expected = report.overflow.map((s) => s.syndromeId).toSet();
      expect(ids, expected, reason: 'AC1 判据：id 集合必须与载荷差集一致');
      expect(ids.contains('P001'), isFalse, reason: '上卡的前 5 条不得出现在溢出集合里');
    },
  );

  test('AC2 不靠 debugPrint：debugPrint 置空后仍能落库（release 同路径）', () async {
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {};
    final pending = <Future<String>>[];
    final sink = _wireSink(db, capture: pending.add);
    setDiagnosisOverflowSink((report) => unawaited(sink(report)));
    try {
      mergeOutputConvergence(_eightDistinct());
      for (final f in pending) {
        await f;
      }
    } finally {
      debugPrint = original;
    }

    final rows = await readOverflowRows();
    expect(rows.length, 1, reason: 'AC2：落库不经 debugPrint 通道 —— 关掉它也必须留下行');
    expect(
      (rows.single['context'] as Map<String, dynamic>)['event'],
      'diagnosis_overflow',
    );
  });

  test('零溢出（≤ 5 条）不写库：不制造每轮一行噪声', () async {
    final pending = <Future<String>>[];
    final sink = _wireSink(db, capture: pending.add);
    setDiagnosisOverflowSink((report) => unawaited(sink(report)));

    final (:displayed, :report) = mergeOutputConvergence([
      for (var i = 1; i <= 4; i++) _s('Q00$i'),
    ]);
    expect(displayed.length, 4);
    expect(report.overflow, isEmpty);

    final rows = await readOverflowRows();
    expect(rows, isEmpty, reason: '没截断就没有「截断发生过」可报');
  });

  test('未注入 sink ⇒ 不写库（行为与改前完全一致，既有用例零影响）', () async {
    setDiagnosisOverflowSink(null);
    final (:displayed, :report) = mergeOutputConvergence(_eightDistinct());
    expect(displayed.length, kMergeDisplayCap);
    expect(report.overflow.length, 3);

    final rows = await readOverflowRows();
    expect(rows, isEmpty, reason: '未装配落点时不得凭空产生日志行');
  });
}
