// ─────────────────────────────────────────────────────────────
// progressive_chunk_steps — 分块段落累加步进（R-019 职责级外提）
//
// 自含纯函数：块阈值由调用方以显式参数传入，不依赖 progressive_diagnosis
// 的私有字段/构造器，故可独立成库（评审 fallback 条款：能外提即外提）。
// ─────────────────────────────────────────────────────────────

/// 从 startIndex 起累加段落，直到累计长度达到块阈值；
/// 返回 (endIndex, reachedThreshold)。
///
/// [chunkSize] = 块阈值（progressive_diagnosis.dart 的 kDiagnosisChunkSize），
/// 显式入参以避免跨库循环依赖。
(int endIndex, bool reachedThreshold) accumulateChunkSpan(
  List<String> paragraphs,
  int startIndex,
  int sepLen,
  int chunkSize,
) {
  var endIndex = startIndex;
  var length = 0;
  var reachedThreshold = false;

  for (var i = startIndex; i < paragraphs.length; i++) {
    final pLen = paragraphs[i].length + sepLen; // 分隔符计入块长
    if (length + pLen >= chunkSize) {
      reachedThreshold = true;
      break;
    }
    length += pLen;
    endIndex = i + 1;
  }
  return (endIndex, reachedThreshold);
}
