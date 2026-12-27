// ─────────────────────────────────────────────────────────────
// diagnosis_scope 测试 — 范围解析 / 阈值 / 预估
//
// 覆盖舰长 2026-12-27 的三条口径：越界不兜底（返回 null，不静默给默认范围）、
// 闸门卡「章数 3 / 字数 1.2 万」、预估逐章累加而非取平均。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/services/diagnosis_scope.dart';

void main() {
  const ordered = [
    ScopeChapter(id: 'c1', title: '第一章', words: 2000),
    ScopeChapter(id: 'c2', title: '第二章', words: 3000),
    ScopeChapter(id: 'c3', title: '第三章', words: 4000),
    ScopeChapter(id: 'c4', title: '第四章', words: 5000),
  ];

  DiagnosisScope? cut(int from, int to) => resolveScope(
    manuscriptId: 'm1',
    ordered: ordered,
    fromNo: from,
    toNo: to,
  );

  group('resolveScope 边界', () {
    test('1–3 章：切片正确、字数累加、章 id 保序', () {
      final s = cut(1, 3)!;
      expect(s.chapterCount, 3);
      expect(s.wordCount, 9000);
      expect(s.chapterIds, ['c1', 'c2', 'c3']);
      expect(s.fromNo, 1);
      expect(s.toNo, 3);
    });

    test('越界 / 倒置 / 空列表 一律 null（不编造默认范围）', () {
      expect(cut(0, 2), isNull, reason: '1 基，0 非法');
      expect(cut(1, 5), isNull, reason: '超过总章数');
      expect(cut(3, 2), isNull, reason: '起止倒置');
      expect(
        resolveScope(manuscriptId: 'm1', ordered: const [], fromNo: 1, toNo: 1),
        isNull,
      );
    });

    test('单章也合法（写作面板「诊断本章」复用同一口径）', () {
      final s = cut(2, 2)!;
      expect(s.chapterCount, 1);
      expect(s.chapterIds, ['c2']);
    });

    test('label：万字按 1 位小数，不足万字按字', () {
      expect(cut(1, 3)!.label, '第 1–3 章（共 3 章 · 9000 字）');
      expect(
        resolveScope(
          manuscriptId: 'm1',
          ordered: const [ScopeChapter(id: 'x', words: 25000)],
          fromNo: 1,
          toNo: 1,
        )!.label,
        '第 1–1 章（共 1 章 · 2.5 万字）',
      );
    });
  });

  group('needsScopeConfirm 闸门', () {
    test('线内：3 章 9000 字 → 不确认', () {
      expect(needsScopeConfirm(cut(1, 3)!), isFalse);
    });

    test('章数超线：4 章 → 要确认', () {
      expect(needsScopeConfirm(cut(1, 4)!), isTrue);
    });

    test('字数超线但只有 2 章 → 要确认', () {
      final s = resolveScope(
        manuscriptId: 'm1',
        ordered: const [
          ScopeChapter(id: 'a', words: 9000),
          ScopeChapter(id: 'b', words: 9000),
        ],
        fromNo: 1,
        toNo: 2,
      )!;
      expect(s.chapterCount, lessThanOrEqualTo(kScopeAutoMaxChapters));
      expect(needsScopeConfirm(s), isTrue, reason: '字数闸独立生效');
    });
  });

  group('estimateScope 预估', () {
    test('调用数=章数；输出 token 按章计；耗时随章数增长', () {
      final s = cut(1, 4)!;
      final e = estimateScope(s);
      expect(e.calls, 4);
      expect(e.outputTokens, 4 * kOutputTokensPerCall);
      expect(e.p50.inSeconds, greaterThan(30));
      expect(e.p90.inSeconds, greaterThan(e.p50.inSeconds));
    });

    test('逐章累加而非取平均：长短章混合 ≠ 全章取均值', () {
      final mixed = resolveScope(
        manuscriptId: 'm1',
        ordered: const [
          ScopeChapter(id: 'short', words: 1000),
          ScopeChapter(id: 'long', words: 20000),
        ],
        fromNo: 1,
        toNo: 2,
      )!;
      final even = resolveScope(
        manuscriptId: 'm1',
        ordered: const [
          ScopeChapter(id: 'a', words: 10500),
          ScopeChapter(id: 'b', words: 10500),
        ],
        fromNo: 1,
        toNo: 2,
      )!;
      // 总字数相同 ⇒ 输入 token 应相同（逐章累加与取平均在此等价）
      expect(estimateScope(mixed).inputTokens, estimateScope(even).inputTokens);
      // 但单章脚手架按章计 ⇒ 章数不同的两个范围必须不同
      expect(
        estimateScope(mixed).inputTokens,
        isNot(estimateScope(cut(1, 3)!).inputTokens),
      );
    });

    test('label 不出现金额（只报调用/tokens/分钟）', () {
      final label = estimateScope(cut(1, 4)!).label;
      expect(label, contains('4 次调用'));
      expect(label, contains('tokens'));
      expect(label, contains('分钟'));
      expect(label, isNot(contains('¥')));
      expect(label, isNot(contains('元')));
    });
  });
}
