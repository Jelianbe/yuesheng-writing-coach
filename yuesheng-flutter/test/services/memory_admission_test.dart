// ─────────────────────────────────────────────────────────────
// memory_admission_test — T-20261206-04 记忆准入闸纯函数单测
//
// 覆盖（每条 AC 一条可红用例；存在性断言不算证明）：
//   R1 模拟来源不准进效果记忆（reason=simulatedNotAllowed）
//   R2 跨章复现才是模式：1 / 2 / 3 个 chapterId 三点边界
//   R3 单次浮现只是观察
//   R4 改主意留痕：旧值保留不覆盖，新旧时点同时可取
//   R5 超上限淘汰最久未激活，被淘汰者带 reason 枚举（非 null）
//   H1 emotionTransient / H2 selfEvaluation / H3 unverifiedSpeculation
//      三个不同枚举值，不许合并
//   P1 无 IO / 无隐含时钟：源码 grep 禁命中 DateTime.now / Clock.now /
//      DateTime.timestamp；行为侧同输入两次判定一致
// ─────────────────────────────────────────────────────────────

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/memory_admission.dart';

DateTime _at(int day) => DateTime.utc(2026, 1, day);

CandidateFact _fact({
  String syndromeId = 'S1',
  String verdict = 'confirmed',
  String chapterId = 'ch1',
  DateTime? occurredAt,
  FactSource source = FactSource.real,
  FactKind kind = FactKind.performance,
}) {
  return CandidateFact(
    syndromeId: syndromeId,
    verdict: verdict,
    chapterId: chapterId,
    occurredAt: occurredAt ?? _at(1),
    source: source,
    kind: kind,
  );
}

MemoryEntry _entry(String id, DateTime activatedAt, String chapterId) {
  return MemoryEntry(
    id: id,
    fact: _fact(chapterId: chapterId, occurredAt: activatedAt),
    activatedAt: activatedAt,
  );
}

Directory _findPackageRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 5; i++) {
    if (Directory('${dir.path}/lib').existsSync() &&
        Directory('${dir.path}/test').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('找不到包根目录（cwd=${Directory.current.path}）');
}

void main() {
  group('R1 模拟来源不准进效果记忆', () {
    test('source=simulated → reject，reason=simulatedNotAllowed', () {
      final decision = MemoryAdmission.hardReject(
        _fact(source: FactSource.simulated),
      );
      expect(decision, isNotNull, reason: '模拟事实必须在准入闸被拦下');
      expect(decision!.verdict, AdmissionVerdict.reject);
      expect(decision.reason, AdmissionReason.simulatedNotAllowed);
      expect(decision.canDriveStrategy, isFalse);
      expect(decision.weight, AdmissionWeight.observation);
    });

    test('对照：source=real 的 performance 不被 R1 拦下', () {
      expect(MemoryAdmission.hardReject(_fact()), isNull);
    });
  });

  group('硬拒三类（各占独立 reason 枚举值）', () {
    test('H1 kind=emotion → reject，reason=emotionTransient', () {
      final decision = MemoryAdmission.hardReject(
        _fact(kind: FactKind.emotion),
      );
      expect(decision, isNotNull);
      expect(decision!.verdict, AdmissionVerdict.reject);
      expect(decision.reason, AdmissionReason.emotionTransient);
    });

    test('H2 kind=selfEval → reject，reason=selfEvaluation', () {
      final decision = MemoryAdmission.hardReject(
        _fact(kind: FactKind.selfEval),
      );
      expect(decision, isNotNull);
      expect(decision!.verdict, AdmissionVerdict.reject);
      expect(decision.reason, AdmissionReason.selfEvaluation);
    });

    test('H3 kind=speculation → reject，reason=unverifiedSpeculation', () {
      final decision = MemoryAdmission.hardReject(
        _fact(kind: FactKind.speculation),
      );
      expect(decision, isNotNull);
      expect(decision!.verdict, AdmissionVerdict.reject);
      expect(decision.reason, AdmissionReason.unverifiedSpeculation);
    });

    test('三个 reason 两两不同（不许合并成一个 reject）', () {
      final h1 = MemoryAdmission.hardReject(_fact(kind: FactKind.emotion))!;
      final h2 = MemoryAdmission.hardReject(_fact(kind: FactKind.selfEval))!;
      final h3 = MemoryAdmission.hardReject(_fact(kind: FactKind.speculation))!;
      expect(h1.reason, isNot(equals(h2.reason)));
      expect(h1.reason, isNot(equals(h3.reason)));
      expect(h2.reason, isNot(equals(h3.reason)));
    });
  });

  group('R2/R3 跨章复现分级（1 / 2 / 3 章三点边界）', () {
    test('R3 单次浮现（1 章）→ observation，不可驱动策略', () {
      final decision = MemoryAdmission.classifyRepetition(
        distinctChapterCount: 1,
      );
      expect(decision.verdict, AdmissionVerdict.accept);
      expect(decision.weight, AdmissionWeight.observation);
      expect(decision.canDriveStrategy, isFalse);
    });

    test('R2 边界：仅 2 个 chapterId → 仍是 observation，不可驱动策略', () {
      final decision = MemoryAdmission.classifyRepetition(
        distinctChapterCount: 2,
      );
      expect(decision.weight, AdmissionWeight.observation);
      expect(decision.canDriveStrategy, isFalse);
    });

    test('R2 跨 3 个不同 chapterId → pattern，可驱动策略', () {
      final decision = MemoryAdmission.classifyRepetition(
        distinctChapterCount: 3,
      );
      expect(decision.weight, AdmissionWeight.pattern);
      expect(decision.canDriveStrategy, isTrue);
    });
  });

  group('R4 改主意要留痕（旧值保留不覆盖）', () {
    test('冲突且新值更晚 → reason=revision，新旧时点同时可取', () {
      final prior = _fact(
        verdict: 'confirmed',
        chapterId: 'ch1',
        occurredAt: _at(1),
      );
      final incoming = _fact(
        verdict: 'rejected',
        chapterId: 'ch2',
        occurredAt: _at(2),
      );

      final outcome = MemoryAdmission.reconcileConflict(
        incoming: incoming,
        prior: prior,
      );

      expect(outcome.superseded, isTrue);
      expect(outcome.reason, AdmissionReason.revision);
      // 旧值保留：旧 verdict 与旧时点仍可从结果取到（不被覆盖）。
      expect(outcome.prior.verdict, 'confirmed');
      expect(outcome.prior.occurredAt, _at(1));
      // 「何时改的主意」= 新值 occurredAt，且新值时点同时可取。
      expect(outcome.revisedAt, _at(2));
      expect(outcome.incoming.occurredAt, _at(2));
    });

    test('对照：新值更早 → 旧值原样保留，不记 revision', () {
      final prior = _fact(
        verdict: 'confirmed',
        chapterId: 'ch1',
        occurredAt: _at(3),
      );
      final incoming = _fact(
        verdict: 'rejected',
        chapterId: 'ch2',
        occurredAt: _at(1),
      );

      final outcome = MemoryAdmission.reconcileConflict(
        incoming: incoming,
        prior: prior,
      );

      expect(outcome.superseded, isFalse);
      expect(outcome.reason, AdmissionReason.none);
      expect(outcome.prior.verdict, 'confirmed');
      expect(outcome.revisedAt, isNull);
    });

    test('对照：verdict 相左但同结论不构成冲突 → 不取代', () {
      final prior = _fact(
        verdict: 'confirmed',
        chapterId: 'ch1',
        occurredAt: _at(1),
      );
      final incoming = _fact(
        verdict: 'confirmed',
        chapterId: 'ch2',
        occurredAt: _at(2),
      );

      final outcome = MemoryAdmission.reconcileConflict(
        incoming: incoming,
        prior: prior,
      );

      expect(outcome.superseded, isFalse);
      expect(outcome.reason, AdmissionReason.none);
    });
  });

  group('R5 上限淘汰也要给理由', () {
    test('超上限 → 淘汰最久未激活条目，被淘汰者带 reason 枚举', () {
      final entries = [
        _entry('oldest', _at(1), 'ch1'),
        _entry('second', _at(2), 'ch2'),
        _entry('third', _at(3), 'ch3'),
        _entry('newest', _at(4), 'ch4'),
      ];

      final evictions = MemoryAdmission.evictOverCapacity(
        entries: entries,
        capacity: 3,
      );

      expect(evictions, hasLength(1));
      final evicted = evictions.single;
      expect(evicted.entry.id, 'oldest', reason: '必须淘汰最久未激活者');
      expect(evicted.reason, AdmissionReason.evictedByCapacity);
      expect(evicted.reason, isNot(AdmissionReason.none));
      // 未被淘汰的三条按 activatedAt 保留。
      final keptIds = entries.map((e) => e.id).toSet()
        ..remove(evicted.entry.id);
      expect(keptIds, {'second', 'third', 'newest'});
    });

    test('对照：未超上限 → 零淘汰', () {
      final entries = [
        _entry('a', _at(1), 'ch1'),
        _entry('b', _at(2), 'ch2'),
        _entry('c', _at(3), 'ch3'),
      ];
      expect(
        MemoryAdmission.evictOverCapacity(entries: entries, capacity: 3),
        isEmpty,
      );
    });
  });

  group('P1 纯函数约束（无 IO / 无隐含时钟）', () {
    test('源码不出现隐式取时：DateTime.now / Clock.now / DateTime.timestamp', () {
      final root = _findPackageRoot();
      final source = File(
        '${root.path}/lib/services/memory_admission.dart',
      ).readAsStringSync();

      expect(source.contains('DateTime.now'), isFalse);
      expect(source.contains('Clock.now'), isFalse);
      expect(source.contains('DateTime.timestamp'), isFalse);
    });

    test('行为确定性：同输入两次准入判定逐字段一致', () {
      final fact = _fact();
      final a = MemoryAdmission.admit(fact, distinctChapterCount: 3);
      final b = MemoryAdmission.admit(fact, distinctChapterCount: 3);
      expect(b.verdict, a.verdict);
      expect(b.reason, a.reason);
      expect(b.weight, a.weight);
      expect(b.canDriveStrategy, a.canDriveStrategy);
    });
  });

  group('组合入口 admit', () {
    test('模拟事实在组合入口同样被硬拒', () {
      final decision = MemoryAdmission.admit(
        _fact(source: FactSource.simulated),
        distinctChapterCount: 3,
      );
      expect(decision.verdict, AdmissionVerdict.reject);
      expect(decision.reason, AdmissionReason.simulatedNotAllowed);
    });

    test('真实 performance 跨三章 → pattern 准入', () {
      final decision = MemoryAdmission.admit(_fact(), distinctChapterCount: 3);
      expect(decision.verdict, AdmissionVerdict.accept);
      expect(decision.weight, AdmissionWeight.pattern);
      expect(decision.canDriveStrategy, isTrue);
    });
  });
}
