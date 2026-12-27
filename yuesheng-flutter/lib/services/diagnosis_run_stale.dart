// ─────────────────────────────────────────────────────────────
// diagnosis_run_stale — 「跑过」不等于「跑的是现在这版正文」
//
// 起因（2026-12-27 舰长点出、主理人核对后确认）：
// `diagnosis_results.chapter_hash` 这一列早就有、`diagnosis_committer` 也在写，
// 但**续跑的 pending 判据只看「doneChapterIds 里有没有」**。于是：用户跑完第 1–3 章
// → 回头改了第 2 章正文 → 再跑范围诊断，第 2 章被当成「已完成」跳过，
// 卡上继续引用一段**已经不存在**的原文当证据。这比重复调用糟得多——那是错的结论。
//
// 修法：把「已完成」收窄成「已完成 **且** 当时的正文指纹等于现在的正文指纹」。
// 指纹不一致的章从 done 里摘出来 ⇒ 自动回到 pending ⇒ 重跑该章。
//
// 纯函数、只读、不碰库：指纹由调用方查好传进来（本文件不 import 仓储，避免成环）。
// ─────────────────────────────────────────────────────────────

import 'diagnosis_run.dart';

/// 把「已完成」按指纹收紧：正文变过的章退回 pending。
///
/// - [currentHashes]：章 id → **当前**正文指纹；
/// - [diagnosedHashes]：章 id → **上次诊断时**记下的指纹（`chapter_hash`）；
/// - 章不在 [currentHashes] 里（已被删 / 查不到）⇒ 不留在 done，也不进 pending 之外
///   的任何地方，交给 `DiagnosisRun` 原有逻辑（pending 只由目标范围决定）。
/// - 上次指纹为 null（v52 前的存量行）⇒ **保守判旧**：算待重跑。宁可多跑一章，
///   也不拿来历不明的旧判词当现在这版的结论。
DiagnosisRun retargetStale({
  required DiagnosisRun run,
  required Map<String, String> currentHashes,
  required Map<String, String?> diagnosedHashes,
}) {
  final stillValid = <String>[
    for (final id in run.doneChapterIds)
      if (_isFresh(id, currentHashes, diagnosedHashes)) id,
  ];
  if (stillValid.length == run.doneChapterIds.length) return run;
  return run.onlyDone(stillValid);
}

bool _isFresh(
  String chapterId,
  Map<String, String> currentHashes,
  Map<String, String?> diagnosedHashes,
) {
  final now = currentHashes[chapterId];
  final then = diagnosedHashes[chapterId];
  if (now == null || then == null) return false;
  return now == then;
}
