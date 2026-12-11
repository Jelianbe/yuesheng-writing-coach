// ─────────────────────────────────────────────────────────────
// input_integrity — 「正文到底进没进 prompt」的只读判据（源面最小通路）
//
// 背景（2026-12-11 调研，见 `.ai/reports/2026-12-11-扫描记录机制-层图与排坑.md`）：
// 六层扫描里**只有 L0 源面知道模型实际收到了什么**，而 L0 被硬边界 1 明令
// 不许参与任何判定 ⇒ `chars_in 3378 < 章正文 3583` 这种输入缺口，架构上不可能
// 被自动发现。本文件是**对硬边界 1 的最小突破**，边界写死在下面：
//
//   1. **只读**：不写库、不进 prompt、不参与任何诊断结论 / 卡面文案；
//   2. **只判一件事**：章正文的首段 20 字 + 末段 20 字双指纹，是否都在
//      实际发出去的这一段文本里（缺一即不完整）；
//   3. **只出日志**：`debugPrint` 一行，不进 UI、不改调用方返回值；
//   4. 失败 / 缺正文一律返回「未测」而不是「通过」——没测过不许读成没问题。
//
// 为什么用双指纹：位置效应实测 `chars_in < 章正文`，若裁在中段，正是模型
// 最不看的位置（双杀）。首尾两处同时缺/在，是「整章进没进」最省事也最难伪造
// 的证据；抽样中段会被「裁掉一小段但首尾都在」蒙混过去。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;

import 'package:writingcoach/services/evidence_in_chapter.dart'
    show ChapterFingerprint, chapterFingerprintOf;

/// 一次入参完整性判定结果。
class InputIntegrity {
  const InputIntegrity({
    required this.measured,
    required this.chapterChars,
    required this.outgoingChars,
    this.missing,
  });

  /// 是否测过（给了正文且非空）。
  final bool measured;

  /// 章正文字数（去空白）。
  final int chapterChars;

  /// 实际发出文本的字数（去空白）。
  final int outgoingChars;

  /// 缺的是哪一端：`head` / `tail` / `head+tail`；`null` = 两端都在或未测。
  final String? missing;

  bool get ok => measured && missing == null;

  /// 一行读数（只进日志，别往 UI 传）。
  String describe() {
    if (!measured) return 'input_integrity=skipped(no_chapter_text)';
    return 'input_integrity=${ok ? 'ok' : 'missing($missing)'} '
        'chapter=$chapterChars outgoing=$outgoingChars';
  }
}

/// 判定章正文是否完整地进了 [outgoingText]（只看双指纹，不做长度推断）。
InputIntegrity assessInputIntegrity({
  required String? chapterText,
  required String outgoingText,
}) {
  final chapter = chapterText?.trim() ?? '';
  final outgoing = outgoingText.trim();
  if (chapter.isEmpty) {
    return const InputIntegrity(
      measured: false,
      chapterChars: 0,
      outgoingChars: 0,
    );
  }
  final ChapterFingerprint fp = chapterFingerprintOf(chapter);
  final missing = fp.missingIn(outgoing);
  return InputIntegrity(
    measured: true,
    chapterChars: chapter.replaceAll(RegExp(r'\s'), '').length,
    outgoingChars: outgoing.replaceAll(RegExp(r'\s'), '').length,
    missing: missing,
  );
}

/// 只读接线：判一次、打一行日志，**不做任何返回、不阻断、不改主链**。
///
/// 调用点必须当成旁路（与 `source_plane_capture` 同纪律）：它挂了也不能
/// 影响诊断。
void reportInputIntegrity({
  required String stage,
  required String? chapterText,
  required String outgoingText,
}) {
  try {
    final verdict = assessInputIntegrity(
      chapterText: chapterText,
      outgoingText: outgoingText,
    );
    debugPrint('[InputIntegrity][$stage] ${verdict.describe()}');
  } catch (e) {
    debugPrint('[InputIntegrity][$stage] probe failed: $e');
  }
}
