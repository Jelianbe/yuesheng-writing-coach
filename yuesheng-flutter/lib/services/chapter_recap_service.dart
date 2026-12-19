// ─────────────────────────────────────────────────────────────
// chapter_recap_service — 摘要层 v1：Refine 顺序滚动章节摘要
//
// 定位（T-20261219-17）：
//   · 只在内存与调用方持有，不写库、不上屏、不接诊断链路；
//   · 机制是 Refine 顺序滚动：第 n 章摘要的输入 = 前序累计摘要（滚动）
//     + 第 n 章正文（超长按既有分块常量切块顺序喂）；
//   · 不是聚类、不是 map-reduce —— Refine 逐块更新运行中的摘要，保住时序与依赖。
//
// 复用而非新造：
//   · 正文哈希：diagnosis_fingerprint.buildDiagnosisFingerprint
//     （与 DiagnosisResults.chapterHash 同一算法，不另写第二套 hash）；
//   · 分块：progressive_diagnosis.splitContent / kDiagnosisChunkThreshold；
//   · 补全通道：注入 [RecapCompleter]（生产走 LlmClient.chatCompletion，
//     本文件不新建通道、不连网）。
// ─────────────────────────────────────────────────────────────

import '../config/shared_constants.dart';
import '../data/database/database.dart';
import '../types/llm_types.dart';
import 'diagnosis_fingerprint.dart';
import 'progressive_diagnosis.dart' show kDiagnosisChunkThreshold, splitContent;

/// 一次补全的可注入回调（单测用假实现；不连网、不烧额度）。
typedef RecapCompleter =
    Future<String> Function(List<ChatMessage> messages, {int? maxTokens});

/// 滚动摘要的一条结果。
class ChapterRecap {
  const ChapterRecap({
    required this.chapterId,
    required this.sortOrder,
    required this.contentHash,
    required this.text,
    required this.isStale,
    required this.priorContextText,
  });

  final String chapterId;
  final int sortOrder;

  /// 章节正文哈希（与 DiagnosisResults.chapterHash 同一算法）。
  final String contentHash;

  /// 本章梗概（滚动摘要文本）。
  final String text;

  /// 正文相对建摘要时是否已变（hash 同源比对，见 [refreshStaleFlags]）。
  final bool isStale;

  /// 可观测性：喂给本章之前拼接的滚动上下文（前序累计梗概），
  /// 供断言与调试；不参与落库。
  final String priorContextText;

  ChapterRecap copyWith({bool? isStale}) => ChapterRecap(
    chapterId: chapterId,
    sortOrder: sortOrder,
    contentHash: contentHash,
    text: text,
    isStale: isStale ?? this.isStale,
    priorContextText: priorContextText,
  );
}

/// 摘要构建结果状态。超限是**显式失败**，不是静默截断。
enum RecapStatus { ok, budgetExceeded }

/// 摘要构建结果。超限即停：[status] = [RecapStatus.budgetExceeded]，
/// 已攒下的部分结果不被当成成功返回。
class RecapResult {
  const RecapResult.ok({required this.recaps})
    : status = RecapStatus.ok,
      reason = null;

  const RecapResult.budgetExceeded({required this.reason, required this.recaps})
    : status = RecapStatus.budgetExceeded;

  final RecapStatus status;
  final List<ChapterRecap> recaps;

  /// 显式失败原因（budgetExceeded 时非空）。
  final String? reason;

  bool get isOk => status == RecapStatus.ok;
}

/// 摘要层 v1 服务：Refine 顺序滚动，超长正文按既有分块常量顺序切块喂。
class ChapterRecapService {
  ChapterRecapService({
    required this.completer,
    this.maxChapters,
    this.maxInputTokens,
    this.maxOutputTokens = 512,
    this.targetSummaryChars = 150,
  });

  final RecapCompleter completer;

  /// 章节数硬上限；null = 不限制。超限即停，不静默截断。
  final int? maxChapters;

  /// 单次喂入上下文的 token 估算上限；null = 不限制。
  final int? maxInputTokens;

  /// 单章梗概输出预留 token。
  final int maxOutputTokens;

  /// 单章梗概目标字数（写进用户提示，供模型压缩口径）。
  final int targetSummaryChars;

  /// 顺序滚动建摘要。预算超限即停并返回 [RecapStatus.budgetExceeded]。
  Future<RecapResult> buildRecaps(List<Chapter> chapters) async {
    final ordered = [...chapters]
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    if (maxChapters != null && ordered.length > maxChapters!) {
      return RecapResult.budgetExceeded(
        reason: 'maxChapters=$maxChapters 上限，实际 ${ordered.length} 章；未静默截断',
        recaps: const [],
      );
    }

    final recaps = <ChapterRecap>[];
    for (final chapter in ordered) {
      final prior = recaps.map((r) => r.text).join('\n');
      final overBudget = _inputBudgetReason(prior, chapter.content);
      if (overBudget != null) {
        return RecapResult.budgetExceeded(reason: overBudget, recaps: recaps);
      }

      var running = '';
      for (final chunk in _chunksOf(chapter.content)) {
        final messages = _messagesFor(
          prior: prior,
          running: running,
          chunk: chunk,
        );
        running = await completer(messages, maxTokens: maxOutputTokens);
      }

      recaps.add(
        ChapterRecap(
          chapterId: chapter.id,
          sortOrder: chapter.sortOrder,
          contentHash: _hashOf(chapter.content),
          text: running,
          isStale: false,
          priorContextText: prior,
        ),
      );
    }
    return RecapResult.ok(recaps: recaps);
  }

  /// 用当前章节正文复核已有梗概的过期标记：正文一变即 `isStale=true`。
  /// 章节缺失（已删）也判为过期。
  List<ChapterRecap> refreshStaleFlags(
    List<ChapterRecap> recaps,
    List<Chapter> chapters,
  ) {
    final byId = {for (final c in chapters) c.id: c};
    return [
      for (final r in recaps)
        r.copyWith(isStale: _isStale(r, byId[r.chapterId])),
    ];
  }

  bool _isStale(ChapterRecap recap, Chapter? chapter) {
    if (chapter == null) return true;
    return recap.contentHash != _hashOf(chapter.content);
  }

  List<String> _chunksOf(String content) {
    if (content.length <= kDiagnosisChunkThreshold) return [content];
    return splitContent(content);
  }

  String? _inputBudgetReason(String prior, String content) {
    if (maxInputTokens == null) return null;
    final estimate = _estimateTokens('$prior\n$content');
    if (estimate > maxInputTokens!) {
      return '输入上下文估算 $estimate tokens 超上限 $maxInputTokens；未静默截断';
    }
    return null;
  }

  List<ChatMessage> _messagesFor({
    required String prior,
    required String running,
    required String chunk,
  }) {
    final userPrompt = StringBuffer();
    if (prior.trim().isNotEmpty) {
      userPrompt.writeln('【前序梗概】');
      userPrompt.writeln(prior);
    }
    if (running.trim().isNotEmpty) {
      userPrompt.writeln('【本章进行中的梗概】');
      userPrompt.writeln(running);
    }
    userPrompt.writeln('【本章正文】');
    userPrompt.writeln(chunk);
    userPrompt.writeln('请把本章梗概压缩到约 $targetSummaryChars 字，只陈述发生了什么。');

    return [
      const ChatMessage(role: 'system', content: _kRecapSystemPrompt),
      ChatMessage(role: 'user', content: userPrompt.toString()),
    ];
  }

  int _estimateTokens(String text) =>
      (text.length * TokenEstimate.charToTokenRatio).round();

  String _hashOf(String content) =>
      buildDiagnosisFingerprint(chapterText: content).chapterHash;
}

const String _kRecapSystemPrompt =
    '你在协助整理一部小说的章节梗概。依据给出的前序梗概与本章正文，'
    '更新本章梗概：保留人物、事件、伏笔与前后照应；不评价写作好坏，'
    '不替作者补写情节。';
