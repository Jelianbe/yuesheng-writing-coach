// ─────────────────────────────────────────────────────────────
// T-20261221-05 第 1 批 · A′ 位次轴去硬闸门门禁断言（AC-A1 / A2 / A3）
//
// 背景（v2 报批稿 §2）：在位名单 = P011 + P004 两条去硬闸门；
// P012 / P013 保留原 band 闸门（待归因分出再议，本批不碰）；P014 不碰。
//
// 判据设计成能变红：
//   AC-A1：改动前 P011 只在 beginning、P004 只在 middle ⇒ 「四次均出现」红；
//          改动后 P011/P004 四次同现，四次输出的行差集 ⊆ P012/P013 行。
//   AC-A2：保留名单 P012/P013 行为零改动（与改动前逐 band 一致）。
//   AC-A3：positionGuidance 提示块与 band 无关，四次渲染逐字节相同；
//          提示句不含 band 实际值、不按 band 挑句。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chunk_prompt.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 四个位次档位：beginning / middle / end / null（拿不到位次 = 不过滤）。
const List<String?> _bands = ['beginning', 'middle', 'end', null];

Map<String?, String> _prompts() => {
  for (final b in _bands)
    b: buildChunkSystemPrompt(const {}, TeachingMode.socratic, b),
};

bool _hasRow(String prompt, String id) =>
    prompt.split('\n').any((line) => line.startsWith('- $id '));

Set<String> _lineSet(String prompt) => prompt.split('\n').toSet();

void main() {
  group('AC-A1 在位两条（P011 / P004）四次零翻转', () {
    test('P011 行与 P004 行四次均出现；四次行差集 ⊆ P012/P013 行', () {
      final prompts = _prompts();

      // 在位两条：四次输出均出现（disabled 为空，不存在「均不出现」侧）。
      for (final entry in prompts.entries) {
        expect(
          _hasRow(entry.value, 'P011'),
          isTrue,
          reason: 'band=${entry.key} 下 P011 应一律可判',
        );
        expect(
          _hasRow(entry.value, 'P004'),
          isTrue,
          reason: 'band=${entry.key} 下 P004 应一律可判',
        );
      }

      // 四次之间按行 diff：差异行集合只允许是含 P012 / P013 的行。
      final nullSet = _lineSet(prompts[null]!);
      for (final entry in prompts.entries) {
        final other = _lineSet(entry.value);
        final diff = other.difference(nullSet).union(nullSet.difference(other));
        for (final line in diff) {
          // 行形如 `- P012 结尾乏力`（要点行）或 `- 撤销 P012（结尾乏力）时：…`（改道行）。
          expect(
            line,
            anyOf(contains('P012'), contains('P013')),
            reason: 'band=${entry.key} 与 null 的差异行只允许是 P012/P013 行',
          );
        }
      }
    });
  });

  group('AC-A2 保留名单两条（P012 / P013）行为零改动', () {
    test('P012 仅 end 出现；P013 仅 middle 出现；null 两者均出现', () {
      final prompts = _prompts();

      expect(_hasRow(prompts['end']!, 'P012'), isTrue);
      expect(_hasRow(prompts['beginning']!, 'P012'), isFalse);
      expect(_hasRow(prompts['middle']!, 'P012'), isFalse);
      expect(_hasRow(prompts[null]!, 'P012'), isTrue);

      expect(_hasRow(prompts['middle']!, 'P013'), isTrue);
      expect(_hasRow(prompts['beginning']!, 'P013'), isFalse);
      expect(_hasRow(prompts['end']!, 'P013'), isFalse);
      expect(_hasRow(prompts[null]!, 'P013'), isTrue);
    });
  });

  group('AC-A3 positionGuidance 提示块与 band 无关', () {
    const hintSentence =
        '位次提示（仅提示，不作准入）：本章处于作品的哪个位置不影响本条是否列入判定——'
        '除 P012/P013 两条按位置判断外，所有条目一律可判。倾向仅供参考：P011 开篇平庸多见于开篇，P004 节奏停滞多见于中段。';

    test('四次渲染的提示块逐字节相同；提示句出现且不含 band 实际值', () {
      final blocks = [
        for (final _ in _bands)
          getDiagnosisConstSections()['positionGuidance']!,
      ];
      for (final block in blocks) {
        expect(block, blocks.first, reason: '提示块不得随 band 变词');
      }

      final block = blocks.first;
      expect(
        block,
        contains(hintSentence),
        reason: '提示句须并入既有 positionGuidance 块',
      );
      expect(block.split(hintSentence).length - 1, 1, reason: '提示句只允许出现一次');

      // 提示句不得含 band 实际值（位次轴三档字面量）。
      for (final bandLiteral in ['beginning', 'middle', 'end']) {
        expect(
          hintSentence,
          isNot(contains(bandLiteral)),
          reason: '提示句不得写入 band 字面量 $bandLiteral',
        );
      }
    });
  });
}
