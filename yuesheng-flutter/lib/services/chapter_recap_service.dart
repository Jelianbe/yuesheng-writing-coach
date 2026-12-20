// ─────────────────────────────────────────────────────────────
// chapter_recap_service — 摘要层 v1：Refine 顺序滚动章节摘要
//
// 定位（T-20261219-17 建服务；T-20261220-03 接线）：
//   · 服务本身只算文本、不碰库；落库与触发由 `chapter_recap_wiring.dart` 负责；
//   · 机制是 Refine 顺序滚动：第 n 章摘要的输入 = 前序累计摘要（滚动）
//     + 第 n 章正文；生产接线只走 [buildSingleChapter]（单章恰好一次调用）；
//   · 不是聚类、不是 map-reduce —— Refine 逐块更新运行中的摘要，保住时序与依赖。
//
// ★ 本文件承载两条禁令常量（[kRecapNotEvidence] / [kRecapNeverPromptInjected]）：
//   摘要只作展示与顺序上下文，**不得作为症候证据、不得进诊断 prompt**。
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

// ─────────────────────────────────────────────────────────────
// 两条**禁令常量**（舰长 2026-12-20 批：要落到代码，不许只写在报告里）
//
// 值本身不进任何 prompt；它们的存在意义是**机器可引用的名字** + guard 测试的锚点。
// ─────────────────────────────────────────────────────────────

/// ★ 摘要不得作为症候证据：recap 是叙述性派生缓存，不可核、不可冲突检测；
/// 症候证据只认 diagnosis 行与 fact 台账（跨章依据优先级：台账 > 摘要）。
const String kRecapNotEvidence = 'recap_is_not_evidence';

/// ★ 不进诊断 prompt：摘要链与诊断链**单向隔离** —— 任何注入/装配模块
/// （`message_injector*` / `diagnosis_injection_*` / `prompt_assembly_service` /
/// `progressive_diagnosis`）一旦 import 本文件即由 guard 测试判红。
const String kRecapNeverPromptInjected = 'recap_never_prompt_injected';

/// 摘要链的系统提示（单章单次与滚动两种入口共用，不另写第二份口径）。
const String kRecapSystemPrompt =
    '你在协助整理一部小说的章节梗概。依据给出的前序梗概与本章正文，'
    '更新本章梗概：保留人物、事件、伏笔与前后照应；不评价写作好坏，'
    '不替作者补写情节。';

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

  /// 单章**单次**调用建摘要（接线层唯一入口）。
  ///
  /// 三条结构性保证（对应「单章 1 次调用 / 超长即 skip / 不循环全书」）：
  ///   · 本方法内 completer **只被调用一次**，没有 chunk 循环；
  ///   · 正文超 [kDiagnosisChunkThreshold] 直接抛 [StateError]（调用方应 skip，
  ///     不许在这里拆块或截断降级）；
  ///   · 入参只有一个章节，**没有**「整本 `List<Chapter>`」的形状 ⇒ 循环全书生成
  ///     经由本方法在结构上不可能发生（backfill 另有静态检查兜底）。
  Future<ChapterRecap> buildSingleChapter({
    required String chapterId,
    required int sortOrder,
    required String content,
    required String prior,
  }) async {
    if (content.length > kDiagnosisChunkThreshold) {
      throw StateError(
        'buildSingleChapter 不接受超长正文（${content.length} > '
        '$kDiagnosisChunkThreshold 字）：调用方应 skip，不许拆块/降级截断',
      );
    }
    final messages = _messagesFor(prior: prior, running: '', chunk: content);
    final text = await completer(messages, maxTokens: maxOutputTokens);
    return ChapterRecap(
      chapterId: chapterId,
      sortOrder: sortOrder,
      contentHash: _hashOf(content),
      text: text,
      isStale: false,
      priorContextText: prior,
    );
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
      const ChatMessage(role: 'system', content: kRecapSystemPrompt),
      ChatMessage(role: 'user', content: userPrompt.toString()),
    ];
  }

  int _estimateTokens(String text) =>
      (text.length * TokenEstimate.charToTokenRatio).round();

  String _hashOf(String content) =>
      buildDiagnosisFingerprint(chapterText: content).chapterHash;
}
