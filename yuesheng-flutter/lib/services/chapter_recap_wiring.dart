// ─────────────────────────────────────────────────────────────
// chapter_recap_wiring — 摘要层接线（落库 + 触发 + 只读读取）
//
// 方案出处：`.ai/reports/2026-12-20-摘要层接线方案.md`（舰长 2026-12-20 已批，
// 并拍板「输入摘要 ≤2000 token」= **只指前序摘要**，不与正文共享额度）。
//
// 三条硬数（改动即需报批，R-027 面）：
//   · 前序摘要输入 ≤ [kRecapPriorMaxChars] 字（`TokenEstimate.charToTokenRatio=1.0`
//     ⇒ 1200 token），不是把正文也塞进这个额度；
//   · 正文 > `kDiagnosisChunkThreshold`（4000 字）⇒ **skip**，不拆块、不降级截断；
//   · 单章输出 ≤ [kRecapMaxOutputTokens] token；单章 completer 恰好 1 次调用。
//
// 结构约束：
//   · **不做 backfill**：本文件没有任何「遍历全书章节生成」的入口，生成只有一个
//     单章方法 [generateForChapter]，入参是**一个** chapterId；
//   · 摘要**不进诊断 prompt**：本文件只被写作页读取与诊断 runner 触发，反向 import
//     由 `test/services/chapter_recap_prompt_guard_test.dart` 判红；
//   · 落点两条 key（`chapter_recap:<id>` / `chapter_recap_meta:<id>`）都已登记进
//     `chapterScopedKeys`，删章一并清（B25 同型缺陷的防点）。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../data/database/database.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/chapter_scoped_keys.dart';
import 'chapter_recap_service.dart';
import 'diagnosis_fingerprint.dart';
import 'progressive_diagnosis.dart' show kDiagnosisChunkThreshold;

/// 前序摘要输入上限（字；`charToTokenRatio=1.0` ⇒ 同值 token）。
const int kRecapPriorMaxChars = 1200;

/// 单章摘要输出 token 上限（与 [ChapterRecapService.maxOutputTokens] 默认值一致）。
const int kRecapMaxOutputTokens = 512;

/// 单章 completer 调用次数上限（硬约束：1；超限即实现错误，不「再试一次看看」）。
const int kRecapMaxCallsPerChapter = 1;

/// 落库 schema 版本（读侧对未知版本当作不存在）。
const int kRecapSchemaVersion = 1;

/// 单章生成结果（供留痕与测试断言；不参与 UI）。
enum RecapOutcome {
  /// 真调用了模型并写成摘要。
  generated,

  /// 同章正文 hash 未变且已有摘要 ⇒ 跳过（省计费）。
  skippedUnchanged,

  /// 正文超 4000 字 ⇒ 跳过、不生成（只写 meta）。
  skippedTooLong,

  /// 正文为空 ⇒ 跳过。
  skippedEmpty,

  /// 同章已有生成在飞 ⇒ 跳过（进程内闸）。
  skippedInFlight,

  /// 调用/写库失败 ⇒ 不写摘要 key，只留痕。
  failed,
}

/// 只读视图：写作页「上一章摘要」用的最小面（**不含**任何写能力）。
class ChapterRecapView {
  const ChapterRecapView({
    required this.chapterId,
    required this.text,
    required this.isStale,
    required this.updatedAtSec,
  });

  final String chapterId;
  final String text;

  /// 正文已改、摘要未重算 ⇒ UI 显示灰态。
  final bool isStale;

  final int updatedAtSec;

  bool get isBlank => text.trim().isEmpty;
}

/// 落库后的摘要记录（含 hash，内部用）。
class _StoredRecap {
  const _StoredRecap({
    required this.text,
    required this.contentHash,
    required this.sortOrder,
    required this.updatedAtSec,
  });

  final String text;
  final String contentHash;
  final int sortOrder;
  final int updatedAtSec;
}

/// 摘要层接线：单章生成 + KV 落库 + 只读读取。
class ChapterRecapWiring {
  ChapterRecapWiring({
    required this.appState,
    required this.chapterRepo,
    this.completer,
    this.modelName = 'unspecified',
    void Function(String message)? logger,
    DateTime Function()? clock,
  }) : _log = logger ?? ((m) => debugPrint('[recap] $m')),
       _clock = clock ?? DateTime.now;

  final AppStateRepository appState;
  final ChapterRepository chapterRepo;

  /// 补全通道；**只读场景可为 null**（读路径不碰模型）。
  final RecapCompleter? completer;

  /// 记账用模型名（读侧不解读，仅随 JSON 落库）。
  final String modelName;

  final void Function(String message) _log;
  final DateTime Function() _clock;

  /// 同章互斥（进程内）。跨章不排队：不同章节可并行。
  final Set<String> _inFlight = <String>{};

  // ════════════ 生成（唯一写路径） ════════════

  /// 为**单章**生成摘要。绝不遍历全书（不做 backfill）。
  ///
  /// 失败语义：抛错一律吞成 [RecapOutcome.failed] 并留痕，**不写摘要 key**、
  /// 不改诊断状态、不影响调用方（诊断已落库）。
  Future<RecapOutcome> generateForChapter(String chapterId) async {
    if (_inFlight.contains(chapterId)) return RecapOutcome.skippedInFlight;
    _inFlight.add(chapterId);
    try {
      return await _generate(chapterId);
    } catch (e) {
      // R-028：不空 catch —— 留痕但不打断诊断
      _log('生成失败（未写摘要 key）：$e');
      return RecapOutcome.failed;
    } finally {
      _inFlight.remove(chapterId);
    }
  }

  Future<RecapOutcome> _generate(String chapterId) async {
    final chapter = await chapterRepo.getChapter(chapterId);
    if (chapter == null) {
      _log('章节不存在，跳过（id=$chapterId）');
      return RecapOutcome.failed;
    }

    final pre = await _preflight(chapter);
    if (pre.stop != null) return pre.stop!;

    final completer = this.completer;
    if (completer == null) {
      _log('未注入 completer，跳过生成（id=$chapterId）');
      return RecapOutcome.failed;
    }

    final prior = await _buildPrior(chapter);
    final call = await _callWithRetry(
      completer: completer,
      chapterId: chapterId,
      chapter: chapter,
      content: chapter.content,
      prior: prior.text,
    );

    if (call.text == null || call.text!.trim().isEmpty) {
      _log('调用失败/${call.attempts} 次后放弃（未写摘要 key）：${call.error}');
      await _writeMeta(
        chapterId,
        status: 'failed',
        attempts: call.attempts,
        reason: call.error?.toString(),
      );
      return RecapOutcome.failed;
    }

    await _storeSuccess(
      chapterId: chapterId,
      chapter: chapter,
      hash: pre.hash,
      text: call.text!,
      attempts: call.attempts,
      prior: prior,
    );
    return RecapOutcome.generated;
  }

  /// 生成前闸门：空正文 / 超阈值 / 正文未变 ⇒ 短路（`stop` 非空即已落 meta）。
  Future<({RecapOutcome? stop, String hash})> _preflight(
    Chapter chapter,
  ) async {
    final content = chapter.content;
    if (content.trim().isEmpty) {
      await _writeMeta(chapter.id, status: 'skipped_empty');
      return (stop: RecapOutcome.skippedEmpty, hash: '');
    }
    // 闸门一：正文超阈值 ⇒ skip，不拆块、不降级截断（舰长硬数）
    if (content.length > kDiagnosisChunkThreshold) {
      await _writeMeta(
        chapter.id,
        status: 'skipped_too_long',
        reason: '正文 ${content.length} 字 > $kDiagnosisChunkThreshold',
      );
      return (stop: RecapOutcome.skippedTooLong, hash: '');
    }
    final hash = _hashOf(content);
    final existing = await _readStored(chapter.id);
    if (existing != null && existing.contentHash == hash) {
      // 幂等：正文没变 ⇒ 不重复计费
      return (stop: RecapOutcome.skippedUnchanged, hash: hash);
    }
    return (stop: null, hash: hash);
  }

  /// 调模型：**只对瞬时失败重试 1 次**；解析/预算类失败不重试（重试只会重复同一结果）。
  Future<({String? text, int attempts, Object? error})> _callWithRetry({
    required RecapCompleter completer,
    required String chapterId,
    required Chapter chapter,
    required String content,
    required String prior,
  }) async {
    final service = ChapterRecapService(
      completer: completer,
      maxOutputTokens: kRecapMaxOutputTokens,
    );
    var attempts = 0;
    String? text;
    Object? lastError;
    while (attempts < 2 && text == null) {
      attempts++;
      try {
        final recap = await service.buildSingleChapter(
          chapterId: chapterId,
          sortOrder: chapter.sortOrder,
          content: content,
          prior: prior,
        );
        text = recap.text;
      } catch (e) {
        lastError = e;
        if (attempts >= 2 || !_isTransient(e)) break;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    return (text: text, attempts: attempts, error: lastError);
  }

  /// 成功落库：摘要 key（JSON v1）+ meta key。
  Future<void> _storeSuccess({
    required String chapterId,
    required Chapter chapter,
    required String hash,
    required String text,
    required int attempts,
    required ({
      String text,
      int? retainedFromSortOrder,
      int droppedChapters,
      bool isMissing,
    })
    prior,
  }) async {
    await appState.setValue(
      chapterRecapKey(chapterId),
      jsonEncode(<String, Object?>{
        'v': kRecapSchemaVersion,
        'hash': hash,
        'text': text,
        'sort_order': chapter.sortOrder,
        'updated_at_sec': _nowSec(),
        'model': modelName,
        'prior_truncated_from': prior.retainedFromSortOrder,
      }),
    );
    await _writeMeta(
      chapterId,
      status: 'generated',
      attempts: attempts,
      priorMissing: prior.isMissing,
      priorTruncatedFrom: prior.retainedFromSortOrder,
      priorDropped: prior.droppedChapters,
    );
  }

  /// 前序梗概：按 sortOrder 由近及远拼，累计超 [kRecapPriorMaxChars] 即**整章丢弃更老者**。
  Future<
    ({
      String text,
      int? retainedFromSortOrder,
      int droppedChapters,
      bool isMissing,
    })
  >
  _buildPrior(Chapter chapter) async {
    final siblings = await chapterRepo.listChapters(chapter.manuscriptId);
    final previous =
        siblings.where((c) => c.sortOrder < chapter.sortOrder).toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    final kept = <String>[];
    var used = 0;
    var dropped = 0;
    int? retainedFrom;

    for (final prev in previous.reversed) {
      final stored = await _readStored(prev.id);
      if (stored == null) continue;
      // 前序摘要已 stale ⇒ 不喂（宁可少喂，不喂错内容）
      if (stored.contentHash != _hashOf(prev.content)) {
        dropped++;
        continue;
      }
      final t = stored.text.trim();
      if (t.isEmpty) continue;
      final add = kept.isEmpty ? t.length : t.length + 1;
      if (used + add > kRecapPriorMaxChars) {
        dropped++;
        continue;
      }
      kept.insert(0, t);
      used += add;
      retainedFrom = prev.sortOrder;
    }

    var text = kept.join('\n');
    if (text.length > kRecapPriorMaxChars) {
      text = text.substring(text.length - kRecapPriorMaxChars);
    }
    return (
      text: text,
      retainedFromSortOrder: retainedFrom,
      droppedChapters: dropped,
      isMissing: kept.isEmpty,
    );
  }

  // ════════════ 读取（只读，无写能力） ════════════

  /// 读单章摘要；缺键/坏 JSON/未知版本一律当**不存在**（不修数据）。
  Future<ChapterRecapView?> readRecap(String chapterId) async {
    final stored = await _readStored(chapterId);
    if (stored == null) return null;
    final chapter = await chapterRepo.getChapter(chapterId);
    final stale =
        chapter == null || stored.contentHash != _hashOf(chapter.content);
    return ChapterRecapView(
      chapterId: chapterId,
      text: stored.text,
      isStale: stale,
      updatedAtSec: stored.updatedAtSec,
    );
  }

  /// 读**上一章**摘要（sortOrder 最近的前一章；无前章 ⇒ null）。
  Future<ChapterRecapView?> readPreviousChapterRecap(String chapterId) async {
    final chapter = await chapterRepo.getChapter(chapterId);
    if (chapter == null) return null;
    final siblings = await chapterRepo.listChapters(chapter.manuscriptId);
    final previous =
        siblings.where((c) => c.sortOrder < chapter.sortOrder).toList()
          ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    if (previous.isEmpty) return null;
    return readRecap(previous.last.id);
  }

  // ════════════ 内部 ════════════

  Future<_StoredRecap?> _readStored(String chapterId) async {
    final raw = await appState.getValue(chapterRecapKey(chapterId));
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      if (decoded['v'] != kRecapSchemaVersion) return null;
      final text = decoded['text'];
      final hash = decoded['hash'];
      if (text is! String || hash is! String || text.trim().isEmpty)
        return null;
      final sortOrder = decoded['sort_order'];
      final updatedAt = decoded['updated_at_sec'];
      return _StoredRecap(
        text: text,
        contentHash: hash,
        sortOrder: sortOrder is int ? sortOrder : 0,
        updatedAtSec: updatedAt is int ? updatedAt : 0,
      );
    } catch (_) {
      // 坏 JSON ⇒ 当不存在（不修数据，下次诊断自然重生成）
      return null;
    }
  }

  Future<void> _writeMeta(
    String chapterId, {
    required String status,
    int attempts = 0,
    String? reason,
    bool priorMissing = false,
    int? priorTruncatedFrom,
    int priorDropped = 0,
  }) async {
    await appState.setValue(
      chapterRecapMetaKey(chapterId),
      jsonEncode(<String, Object?>{
        'v': kRecapSchemaVersion,
        'status': status,
        'attempts': attempts,
        'at_sec': _nowSec(),
        'reason': reason,
        'prior_missing': priorMissing,
        'prior_truncated_from': priorTruncatedFrom,
        'prior_dropped': priorDropped,
      }),
    );
  }

  /// 只重试**瞬时**失败（网络/5xx/超时）；解析失败、预算超限不重试。
  bool _isTransient(Object error) {
    if (error is TimeoutException) return true;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return true;
        case DioExceptionType.badResponse:
          final code = error.response?.statusCode ?? 0;
          return code >= 500 || code == 429;
        case DioExceptionType.transformTimeout:
        case DioExceptionType.badCertificate:
        case DioExceptionType.cancel:
        case DioExceptionType.unknown:
          return false;
      }
    }
    return false;
  }

  int _nowSec() => _clock().millisecondsSinceEpoch ~/ 1000;

  String _hashOf(String content) =>
      buildDiagnosisFingerprint(chapterText: content).chapterHash;
}
