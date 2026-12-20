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

import '../data/database/database.dart';
import '../types/llm_types.dart';
import 'diagnosis_fingerprint.dart';
import 'progressive_diagnosis.dart' show kDiagnosisChunkThreshold;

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

  /// 正文相对建摘要时是否已变（hash 同源比对；stale 判定唯一真源在
  /// `ChapterRecapWiring.readRecap`，本类不再自带第二套）。
  final bool isStale;

  /// 可观测性：喂给本章之前拼接的滚动上下文（前序累计梗概），
  /// 供断言与调试；不参与落库。
  final String priorContextText;
}

/// 摘要层 v1 服务：**单章单次调用**；本类不提供任何多章 / 分块 API。
///
/// ★ T-20261220-04（舰长裁 A.1）：多章滚动入口 `buildRecaps` 连同
///   `maxChapters` / `maxInputTokens` / `_chunksOf` / `_inputBudgetReason`
///   及其 5 例测试**一并删除**。理由不是「代码干净」，而是**反向验收的强度**：
///   留着一个被 guard 禁掉的实现，等于把「禁止 backfill」寄托在一条名字扫描上；
///   删掉之后，绕过它只能靠有人**重新写一个循环实现**，那时 review 会看见。
///   ⇒ **本类不存在多章循环 API 才是唯一保证**；guard 绿 ≠ 无 backfill 实现。
class ChapterRecapService {
  ChapterRecapService({
    required this.completer,
    this.maxOutputTokens = 512,
    this.targetSummaryChars = 150,
  });

  final RecapCompleter completer;

  /// 单章梗概输出预留 token。
  final int maxOutputTokens;

  /// 单章梗概目标字数（写进用户提示，供模型压缩口径）。
  final int targetSummaryChars;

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
    final messages = _messagesFor(prior: prior, chunk: content);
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

  List<ChatMessage> _messagesFor({
    required String prior,
    required String chunk,
  }) {
    final userPrompt = StringBuffer();
    if (prior.trim().isNotEmpty) {
      userPrompt.writeln('【前序梗概】');
      userPrompt.writeln(prior);
    }
    userPrompt.writeln('【本章正文】');
    userPrompt.writeln(chunk);
    userPrompt.writeln('请把本章梗概压缩到约 $targetSummaryChars 字，只陈述发生了什么。');

    return [
      const ChatMessage(role: 'system', content: kRecapSystemPrompt),
      ChatMessage(role: 'user', content: userPrompt.toString()),
    ];
  }

  String _hashOf(String content) =>
      buildDiagnosisFingerprint(chapterText: content).chapterHash;
}
