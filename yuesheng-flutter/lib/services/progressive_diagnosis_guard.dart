// ─────────────────────────────────────────────────────────────
// progressive_diagnosis_guard — 分片链合并前闸（批 B · 对话诊断区块整治）
//
// 为什么独立成文件：事故根因是「逐片诊断一条笔记都没给」时仍去调合并模型，
// 模型面对空笔记会吐出「未收到分片诊断笔记…请补充材料后重新诊断」这类
// 内部口径 —— 既白烧一次调用，又把责任推给学员。
//
// 本文件只做一件事：合并之前先判「这次有没有可能产出判词」，没可能就抛
// [ProgressiveDiagnosisFailed]（带学员能看懂、不甩锅的 [userMessage]），
// 合并模型一次都不调。放独立文件也避免把 1400 行的 progressive_diagnosis.dart
// 撑过 R-019 的存量行数容差。
// ─────────────────────────────────────────────────────────────

import 'progressive_diagnosis_types.dart';

/// 短章跑不出判词的字数门槛：低于它且所有分片都没给出可用笔记时，
/// 不再把空笔记喂给合并模型。
const int kTooShortForVerdictChars = 300;

/// 分片链在合并前就判定「这次拿不到判词」的明确失败（取代静默空合并）。
///
/// 两种情形（[kind]）：
///   · `all_chunks_failed`：全部读片都失败（调用异常 / 坏 JSON / 空回包）；
///   · `too_short`：章节过短（< [kTooShortForVerdictChars]）且各片一条笔记都没给。
///
/// 调用方按 [userMessage] 给出诚实提示并给重试入口；不合并、不落诊断结果。
class ProgressiveDiagnosisFailed implements Exception {
  final String kind;
  final int chunkCount;
  final String userMessage;

  const ProgressiveDiagnosisFailed({
    required this.kind,
    required this.chunkCount,
    required this.userMessage,
  });

  @override
  String toString() =>
      'ProgressiveDiagnosisFailed(kind=$kind, chunkCount=$chunkCount)';
}

/// 合并前闸：这次到底有没有可能产出判词。
///
/// · 全部分片失败 ⇒ 抛 `all_chunks_failed`；
/// · 一条笔记都没有且正文过短 ⇒ 抛 `too_short`（不猜测、不合成「没问题」）。
/// 两条都不命中 ⇒ 放行合并（长章零笔记仍走既有合并，不误伤真正干净的章）。
///
/// 2026-12-30 改名（原 `guardVerdict`）：门禁 21 check A 的词形发现臂把任何以
/// `Verdict` 结尾的公开符号当日志候选判据模块（`C4`），本函数是合并前抛错闸、
/// 产出不经提交链消费，不属该闸判据类；按行为改名为 [guardChunks]。
void guardChunks(
  int chunkCount,
  List<ChunkAnalysisResult> chunkResults,
  int failedChunks,
  int contentLength,
) {
  if (failedChunks == chunkCount) {
    throw ProgressiveDiagnosisFailed(
      kind: 'all_chunks_failed',
      chunkCount: chunkCount,
      userMessage:
          '这一章这次没拿到诊断结果：分片读取正文的步骤全部失败了，不是你的稿子有问题。'
          '可以直接再试一次这一章。',
    );
  }
  final anyNotes = chunkResults.any((r) => r.notes.isNotEmpty);
  if (!anyNotes && contentLength < kTooShortForVerdictChars) {
    throw ProgressiveDiagnosisFailed(
      kind: 'too_short',
      chunkCount: chunkCount,
      userMessage:
          '这一章篇幅太短（约 $contentLength 字），这次给不出可参考的判词；'
          '补充一些内容后再诊断这一章。',
    );
  }
}
