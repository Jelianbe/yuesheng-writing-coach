// ─────────────────────────────────────────────────────────────
// protocol_block_strip_diff_test — 协议块剥离归一的**差分对拍**（T-20261220-04 B2）
//
// 目的不是「跑绿就算」，而是把**归一前的两份同构五步链**原样留成 oracle
// （`_legacyStripProtocolBlocks`），与归一后的 `stripAllProtocolBlocks`
// 在样本集上**逐字节比对**。全等才允许切调用点；任何一条不等 ⇒ 停下分类
// （旧实现的容错 bug / 新实现退化）。
//
// 样本来源：
//   ① 既有测试真实喂过的畸形输入（llm_output_guard / diagnosis_parser /
//      fact / genui / training parser 测试里的半截块、多块、围栏形）；
//   ② 手造边界 ≥12 条（标记在句首/句中/句尾、缺右标记、重复块、块内嵌块、
//      全角方括号、CRLF、尾部空白、只有标记、空串、正文出现标记字样）。
//
// ★ 保留理由（勿删）：以后任何人改 `strip*Block` 的任何一族，这条对拍都会
//   立刻指出「哪一族、哪条样本、差在哪个字符」——这是族间干扰的唯一探针。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/services/chat_training_parser.dart'
    show stripTrainingBlock;
import 'package:writingcoach/services/diagnosis_parser.dart'
    show stripDiagnosisBlock;
import 'package:writingcoach/services/fact_parser.dart' show stripFactBlock;
import 'package:writingcoach/services/genui_parser.dart' show stripGenuiBlock;
import 'package:writingcoach/services/outline_parser.dart'
    show stripOutlineBlock;
import 'package:writingcoach/services/protocol_block_strip.dart';

/// **归一前原文**（`DiagnosisFlowHandler._stripProtocolBlocks` 逐字复制）。
///
/// 这是 oracle，不是待投产代码；改它 = 让对拍失去意义。
String _legacyStripProtocolBlocks(String content) {
  var cleaned = stripOutlineBlock(content);
  cleaned = stripFactBlock(cleaned);
  cleaned = stripGenuiBlock(cleaned);
  cleaned = stripTrainingBlock(cleaned);
  return stripDiagnosisBlock(cleaned);
}

/// 样本表：name → 输入。逐条与 oracle 对拍。
final Map<String, String> _samples = {
  // ── ① 既有测试真实畸形输入（形态取自各族 parser 测试） ──
  'diag_full_block':
      '先看这段。\n[YS_DIAGNOSIS]{"syndromes":[]}[/YS_DIAGNOSIS]\n继续写。',
  'diag_unclosed': '开头一句。[YS_DIAGNOSIS]{"syndromes":[]',
  'diag_only_marker': '[YS_DIAGNOSIS]',
  'fact_full_block': '事实在前。[YS_FACT]{"a":1}[/YS_FACT]事实在后。',
  'genui_fence_block': '卡片：```genui\n{"x":1}\n```收尾。',
  'training_full_block': '评估：[YS_TRAINING]{"score":3}[/YS_TRAINING]结束。',

  // ── ② 手造边界（≥12） ──
  'empty': '',
  'plain_text': '这段没有任何协议块，应当原样返回。',
  'marker_word_in_prose': '正文里提到 [YS_ 开头的东西但不是真标记，应当原样。',
  'multi_blocks_two_diag':
      'A[YS_DIAGNOSIS]{"a":1}[/YS_DIAGNOSIS]B[YS_DIAGNOSIS]{"b":2}[/YS_DIAGNOSIS]C',
  'mixed_families':
      '甲[YS_OUTLINE]{"o":1}[/YS_OUTLINE]乙[YS_FACT]{"f":2}[/YS_FACT]'
      '丙[YS_TRAINING]{"t":3}[/YS_TRAINING]丁[YS_DIAGNOSIS]{"d":4}[/YS_DIAGNOSIS]戊',
  'nested_marker_in_block':
      '前[YS_FACT]{"x":"[YS_DIAGNOSIS]"}[YS_DIAGNOSIS]{"y":1}[/YS_DIAGNOSIS]后',
  'crlf_lines': '第一行\r\n[YS_DIAGNOSIS]{"a":1}[/YS_DIAGNOSIS]\r\n第二行',
  'fullwidth_brackets': '全角：【YS_DIAGNOSIS】{"a":1}【/YS_DIAGNOSIS】',
  'trailing_spaces_after_unclosed': '话。[YS_DIAGNOSIS]{"a":1}   ',
  'block_at_start': '[YS_DIAGNOSIS]{"a":1}[/YS_DIAGNOSIS]只有正文。',
  'block_at_end': '只有正文。[YS_DIAGNOSIS]{"a":1}[/YS_DIAGNOSIS]',
  'adjacent_unclosed_then_closed':
      '甲[YS_DIAGNOSIS]{"a":1}乙[/YS_DIAGNOSIS]丙[YS_DIAGNOSIS]{"b":2}[/YS_DIAGNOSIS]',
  'whitespace_only': '   \n\t  ',
  'long_prose_around':
      '${List.filled(40, '很长正文').join()}[YS_DIAGNOSIS]{"a":1}[/YS_DIAGNOSIS]'
      '${List.filled(40, '尾部正文').join()}',
};

void main() {
  group('B2 差分对拍：stripAllProtocolBlocks ≡ 旧五步链', () {
    _samples.forEach((name, input) {
      test('样本 $name：逐字节全等', () {
        final legacy = _legacyStripProtocolBlocks(input);
        final unified = stripAllProtocolBlocks(input);
        expect(
          unified,
          legacy,
          reason: '样本「$name」新旧实现不等：\n旧=<${_esc(legacy)}>\n新=<${_esc(unified)}>',
        );
      });
    });

    test('样本数自检（≥16：防样本表被悄悄掏空造成假绿）', () {
      expect(_samples.length, greaterThanOrEqualTo(16));
    });

    test('幂等：剥过的不再变（两条实现都满足，切点安全）', () {
      for (final entry in _samples.entries) {
        final once = stripAllProtocolBlocks(entry.value);
        expect(stripAllProtocolBlocks(once), once, reason: entry.key);
      }
    });
  });
}

/// 比对失败时把控制字符显形，避免「看起来一样」的假象。
String _esc(String s) =>
    s.replaceAll('\r', r'\r').replaceAll('\n', r'\n').replaceAll('\t', r'\t');
