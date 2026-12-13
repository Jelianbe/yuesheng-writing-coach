// ─────────────────────────────────────────────────────────────
// G-17 证据过滤闸 + evidenceMap 回读旁路（2026-12-13 · 甲档 A 类）
//
// 【断点真相（本批静态追链结论）】
//   diagnosis_results.syndromes 里**存了** evidence；但复核装配
//   （message_injector_diagnosis.injectStructuredSyndromeContext）从不传
//   evidenceMap ⇒ buildStructuredSyndromeContext 恒 null ⇒ buildEvidenceText
//   恒返回 ''。定性：**存了没取 + 装配没传**，不是上游没存。
//
// 【本批只落两件，都不开注入】
//   (a) 过滤闸：buildEvidenceText 增 chapterText 入参，只留逐字落本章正文的引文
//       （复用 sliceCompare 四态）；未核 / 编造 / 片段不足 ⇒ 空串。fail-closed。
//   (b) 旁路：evidenceMap 由 diagnosis_results 回读，但开关
//       kEnableDiagnosisEvidenceInjection 默认 false ⇒ 与今日逐字一致。
//
// 【判据边界】本文件证明的是「纯函数 + 装配开关默认关」的静态/夹具层；
//   **真机模型输入是否变化未验**（本批 ¥0.00，未触真模型），层级照实记在台账。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_context_builder.dart';
import 'package:writingcoach/services/chat_context_syndrome_sections.dart'
    show buildEvidenceText;
import 'package:writingcoach/services/message_injector_diagnosis.dart'
    show kEnableDiagnosisEvidenceInjection;
import 'package:writingcoach/types/teaching_types.dart';

/// 章正文样本（子串命中用；改动本串须同步改下面每条的期望）。
const String _chapter = '他站在门口，看着远方的雨。雨很大，路都看不清了。';

Map<String, SyndromeEvidence> _mapOf(List<String> quotes) => {
  'P001': SyndromeEvidence(
    evidence: quotes,
    explanation: '情绪写在雨里',
    diagnosedAt: 1,
  ),
};

const _focus = ActiveFocusContext(
  focusId: 'P001',
  source: FocusSource.aiSuggested,
  reason: '测试焦点',
);

void main() {
  group('A · 过滤闸 buildEvidenceText', () {
    test('A1 无正文 ⇒ 空串（未测不等于有据，fail-closed）', () {
      final text = buildEvidenceText(_mapOf(['雨很大，路都看不清了。']), 'P001');
      expect(text, '', reason: '未传正文却装配了证据 ⇒ fail-open（G-17 病灶复现）');
    });

    test('A2 逐字命中正文 ⇒ 装配该引文', () {
      final text = buildEvidenceText(
        _mapOf(['雨很大，路都看不清了。']),
        'P001',
        chapterText: _chapter,
      );
      expect(text.contains('文本证据'), isTrue);
      expect(text.contains('雨很大，路都看不清了。'), isTrue);
    });

    test('A3 归一化后命中（引号族折叠，sameWords）⇒ 放行', () {
      const ch = '他低声说：“雨很大，路都看不清了。”';
      final text = buildEvidenceText(
        _mapOf(['他低声说:"雨很大，路都看不清了。"']),
        'P001',
        chapterText: ch,
      );
      expect(text.contains('文本证据'), isTrue, reason: 'sameWords 应放行');
    });

    test('A4 像但不对（altered）⇒ 不进装配文本', () {
      // 19 字引文，只差 1 字（重合率 0.947 ≥ 0.85 ⇒ altered，不是 notFound）
      final text = buildEvidenceText(
        _mapOf(['他看着远方的雨。雨很太，路都看不清了。']),
        'P001',
        chapterText: _chapter,
      );
      expect(text, '', reason: 'altered 属「编得像证据」，门禁只认 exact/sameWords');
    });

    test('A5 编造（notFound）⇒ 不进装配文本', () {
      final text = buildEvidenceText(
        _mapOf(['这是一条完全编造的引文内容']),
        'P001',
        chapterText: _chapter,
      );
      expect(text, '');
    });

    test('A6 片段不足（短于 4 字，skipped）⇒ 不进装配文本', () {
      final text = buildEvidenceText(
        _mapOf(['雨']),
        'P001',
        chapterText: _chapter,
      );
      expect(text, '', reason: '短引文是假阳性来源，不进分母也不进装配');
    });

    test('A7 混合：真引文保留、编造丢弃', () {
      final text = buildEvidenceText(
        _mapOf(['这是一条完全编造的引文内容', '雨很大，路都看不清了。']),
        'P001',
        chapterText: _chapter,
      );
      expect(text.contains('雨很大，路都看不清了。'), isTrue);
      expect(text.contains('编造'), isFalse);
    });

    test('A8 全部不核 ⇒ 空串（不是「留下空壳段」）', () {
      final text = buildEvidenceText(
        _mapOf(['这是一条完全编造的引文内容', '雨']),
        'P001',
        chapterText: _chapter,
      );
      expect(text, '');
    });

    test('A9 最多取 2 条（既有截断口径不变）', () {
      final text = buildEvidenceText(
        _mapOf(['他站在门口', '看着远方的雨。', '路都看不清了。']),
        'P001',
        chapterText: _chapter,
      );
      expect(text.contains('他站在门口'), isTrue);
      expect(text.contains('看着远方的雨。'), isTrue);
      expect(text.contains('路都看不清了。'), isFalse);
    });

    test('A10 单条超 60 字截断（与改动前同一口径）', () {
      final long = '看着远方的雨。' * 10;
      final text = buildEvidenceText(
        _mapOf([long]),
        'P001',
        chapterText: '$_chapter$long',
      );
      expect(text.contains('...'), isTrue);
    });
  });

  group('B · 装配连通与开关默认关', () {
    test('B1 开关默认 false（钉住「本批不开注入」）', () {
      expect(kEnableDiagnosisEvidenceInjection, isFalse);
    });

    test('B2 开关关的同型调用（evidenceMap 有值、无正文）⇒ 与今日一致：无证据段', () {
      final assembled = buildStructuredSyndromeContext(
        [
          const ActiveSyndromeView(
            syndromeId: 'P001',
            syndromeName: '情绪标签化',
            severity: Severity.l2,
          ),
        ],
        activeFocus: _focus,
        evidenceMap: _mapOf(['雨很大，路都看不清了。']),
      );
      expect(
        assembled.contains('文本证据'),
        isFalse,
        reason: '正文未到装配层时不得装配证据（否则就是「未核也注入」）',
      );
    });

    test('B3 闸与装配真的连通：给了正文与真引文 ⇒ 证据段出现', () {
      final assembled = buildStructuredSyndromeContext(
        [
          const ActiveSyndromeView(
            syndromeId: 'P001',
            syndromeName: '情绪标签化',
            severity: Severity.l2,
          ),
        ],
        activeFocus: _focus,
        evidenceMap: _mapOf(['雨很大，路都看不清了。']),
        chapterText: _chapter,
      );
      expect(
        assembled.contains('文本证据'),
        isTrue,
        reason: '闸若没接到装配链，这条会红（证明不是装饰性参数）',
      );
      expect(assembled.contains('雨很大，路都看不清了。'), isTrue);
    });

    test('B4 非 focus 摘要不带证据（分级口径未变）', () {
      final assembled = buildStructuredSyndromeContext(
        [
          const ActiveSyndromeView(
            syndromeId: 'P002',
            syndromeName: '信息倾倒',
            severity: Severity.l2,
          ),
        ],
        activeFocus: _focus,
        evidenceMap: {
          'P002': const SyndromeEvidence(
            evidence: ['雨很大，路都看不清了。'],
            explanation: '情绪写在雨里',
            diagnosedAt: 1,
          ),
        },
        chapterText: _chapter,
      );
      expect(assembled.contains('文本证据'), isFalse);
      // 非 focus 仍带一句诊断理由（explanation 通路未受本批影响）
      expect(assembled.contains('情绪写在雨里'), isTrue);
    });
  });
}
