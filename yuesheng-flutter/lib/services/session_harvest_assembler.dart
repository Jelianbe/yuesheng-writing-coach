// ─────────────────────────────────────────────────────────────
// SessionHarvestAssembler — 会话收口卡装配器（T-20261018-02 · A 议题）
//
// 职责：诊断完成后（handleComplete 汇聚点）判定触发条件 + 装配
// [SessionHarvestPayload] + 插卡。**只装配事实，零 LLM、零评价**
// （R-009 红线：卡片无「进步/变好/达成」类语——见 SessionHarvestCard 头注）。
//
// 触发口径（设计批 §一，先写死）——三选一即出卡：
//   ① 会话累计诊断次数 >= 2（首次诊断不收口：单次无「对比」可陈述）；
//   ② 本会话 M4 完成候选在场（成稿事实，最高优先）；
//   ③ 本会话存在训练记录。
//   三路全空 ⇒ 不出卡（不造死卡）。
//
// ★ 口径登记（舰长 2026-10-18「批」同批裁定：按登记接受，不改行为）：
//   设计批 §一.2 原文为「候选**新出现**（本次诊断期间产生）」，本实现按
//   「在场」判定。二者行为等价——§二 成稿节本就「在场才出」，且触发①
//   （诊断>=2 次）已覆盖全部复诊场景；差异仅在措辞层，不改变任何产品
//   语义。变量名 hasCandidate 即此口径（勿改名回 hasNewCandidate——那会
//   暗示未实现的「新出现」语义）。
//
// C 子件（M4 接线）：成稿节消费 ChapterCompletionQuerier.queryBySession ——
// 该查询器的第一个消费方（活性审查 T-20261018-01 断桥修复第一件）。
//
// 独立类纪律（R-010）：不改 handleComplete 本体签名——由 runner 在
// handleComplete 尾部 await 一次 [assembleAndInsert]；失败静默留痕
// 不阻断主流程（对齐候选区失败静默先例）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/database/database.dart'
    show DiagnosisRow, Message, TrainingResultRow;
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/session_repository.dart';
import '../data/repositories/training_result_repository.dart';
import 'chapter_completion_querier.dart';
import 'chapter_completion_aggregator.dart';
import 'message_card_service.dart';
import 'syndrome_registry.dart' show syndromeNameOf;

class SessionHarvestAssembler {
  final DiagnosisRepository diagRepo;
  final TrainingResultRepository trainingRepo;
  final ChapterCompletionQuerier completionQuerier;
  final SessionRepository sessionRepo;

  const SessionHarvestAssembler({
    required this.diagRepo,
    required this.trainingRepo,
    required this.completionQuerier,
    required this.sessionRepo,
  });

  /// 诊断完成后的收口入口（handleComplete 尾部调用一次）。
  ///
  /// [currentSyndromes] 本次诊断的症候集（id, severity——由诊断链完成时
  /// 在场的数据直传，避免二次解析）；[nextFocusId] 本轮焦点（可空）。
  /// 失败静默（留痕 debugPrint，不阻断诊断主流程）。
  Future<void> assembleAndInsert({
    required String sessionId,
    required List<({String id, String severity})> currentSyndromes,
    String? nextFocusId,
  }) async {
    try {
      final payload = await _buildPayload(
        sessionId: sessionId,
        currentSyndromes: currentSyndromes,
        nextFocusId: nextFocusId,
      );
      if (payload == null) return; // 触发条件全不满足：不出卡
      await insertSessionHarvestCard(sessionRepo, sessionId, payload);
    } catch (e) {
      debugPrint('[SessionHarvest] 装配失败，不阻断诊断主流程: $e');
    }
  }

  /// 装配 payload；三条件全不满足返回 null。
  Future<SessionHarvestPayload?> _buildPayload({
    required String sessionId,
    required List<({String id, String severity})> currentSyndromes,
    String? nextFocusId,
  }) async {
    // T-20261225 失败轮闸（真机 2026-12-25 02:38 / session da02634c）：本轮已被判
    // 失败时 `getLatestDiagnosis` 读到的是**上一轮**旧行，卡面「本次收获 · 第 N 次
    // 诊断 / 本章报出 X 条」会把上一轮数字说成本轮成果 —— 与失败卡同屏即伪造完整。
    // 失败行由发送链路在 onComplete **之前**落库（截断闸 / 传输失败同一条），故此刻
    // 消息序已可判。
    if (roundEndedInFailure(await sessionRepo.listMessages(sessionId))) {
      return null;
    }
    // 次数与「与上次相比」都要历史（含 replaced 旧行）：replace 标行不删行后，
    // 有效行只剩「每章一行」，若用有效行计数，同章第二次诊断会显示「第 1 次」
    // 且收口卡不触发（diagnosisCount >= 2 永假）。
    final history = await diagRepo.listAllDiagnosisHistory(sessionId);
    final diagnosisCount = history.length;
    final training = await trainingRepo.queryBySession(sessionId);
    final completion = await completionQuerier.queryBySession(sessionId);

    // 触发判定（三选一）
    final hasCandidate = completion.candidates.isNotEmpty;
    final shouldEmit =
        diagnosisCount >= 2 || hasCandidate || training.isNotEmpty;
    if (!shouldEmit) return null;

    final counts = _severityCountsOf(currentSyndromes);
    return SessionHarvestPayload(
      diagnosisCount: diagnosisCount,
      l1Count: counts.$1,
      l2Count: counts.$2,
      l3Count: counts.$3,
      diff: await _buildDiff(history, currentSyndromes),
      training: _buildTraining(training),
      completion: _buildCompletion(completion),
      nextFocusName: nextFocusId == null ? null : syndromeNameOf(nextFocusId),
    );
  }

  /// severity 计数 → (L1, L2, L3)。
  (int, int, int) _severityCountsOf(
    List<({String id, String severity})> syndromes,
  ) {
    var l1 = 0, l2 = 0, l3 = 0;
    for (final s in syndromes) {
      switch (s.severity) {
        case 'L1':
          l1++;
        case 'L2':
          l2++;
        default:
          l3++;
      }
    }
    return (l1, l2, l3);
  }

  /// 对比节：与上一次诊断（history[1]——history[0] 是本次）；无历史 = null。
  ///
  /// AC2②（2026-12-13 · A 类）：消失的症候按「症候行是否已 resolved」拆两键——
  /// [HarvestDiff.confirmedRemoved]（显式解除）/ [HarvestDiff.notRepeated]（未复报）。
  /// 判定只用既有症候行字段（status），不新增模型字段、不改提示词。
  /// 无历史 ⇒ 不查 resolved（省一次读库，且对比节本就不渲染）。
  Future<HarvestDiff?> _buildDiff(
    List<DiagnosisRow> history,
    List<({String id, String severity})> currentSyndromes,
  ) async {
    if (history.length < 2) return null;
    final sessionId = history[1].sessionId;
    final prev = _parseSyndromeIds(history[1].syndromes);
    final cur = currentSyndromes.map((s) => s.id).toSet();

    // 第 14 处读点（2026-12-14 · 舰长批）：用户已移除的症候（`removed_at` 非空）
    // 一律**不参与**对比节——两侧都剔除，得到「有效集合」。
    //
    // 语义（舰长裁定）：「已移除但本轮被模型复报」**不计 `confirmed_removed`**——
    // 它没有「消失」事实，只是没被采纳；剔除后该 id 既不进 `recurring`、
    // 也不进 `confirmedRemoved`、也不进 `added`。移除本身也不该被记成
    // `notRepeated`（那是「本轮没再报」的陈述，不是「用户不要了」）。
    final removedIds = await diagRepo.removedSyndromeIds(sessionId);
    final prevEff = removedIds.isEmpty ? prev : prev.difference(removedIds);
    final curEff = removedIds.isEmpty ? cur : cur.difference(removedIds);

    final gone = prevEff.difference(curEff);
    final resolvedIds = gone.isEmpty
        ? const <String>{}
        : await diagRepo.resolvedSyndromeIds(sessionId);
    final confirmed = gone.where(resolvedIds.contains).length;
    return HarvestDiff(
      added: curEff.difference(prevEff).length,
      confirmedRemoved: confirmed,
      notRepeated: gone.length - confirmed,
      recurring: curEff.intersection(prevEff).length,
    );
  }

  /// 训练节：无训练记录 = null。
  HarvestTraining? _buildTraining(List<TrainingResultRow> training) {
    if (training.isEmpty) return null;
    return HarvestTraining(
      attempts: training.length,
      passed: training.where((t) => t.result == 'passed').length,
    );
  }

  /// 成稿节（C 子件 / M4）：最新候选事实快照——只报数字，无成败语。
  HarvestCompletion? _buildCompletion(ChapterCompletionReport completion) {
    if (completion.candidates.isEmpty) return null;
    final latest = completion.candidates.last;
    return HarvestCompletion(
      goalWords: latest.goalWords,
      wordCount: latest.wordCount,
    );
  }

  /// 解析历史诊断行的症候 id 集（防 JSON 损坏——空集降级，不抛错）。
  Set<String> _parseSyndromeIds(String raw) {
    if (raw.isEmpty) return const <String>{};
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map(
            (e) =>
                e is Map<String, dynamic> ? e['syndrome_id'] as String? : null,
          )
          .whereType<String>()
          .toSet();
    } catch (_) {
      return const <String>{};
    }
  }
}

/// 本轮是否已被判失败：最后一条 user 消息之后出现过 `diagnosis_failed` 行。
///
/// 判据只读消息序（`listMessages` 按 timestamp 升序、同秒保持插入序）：
/// 失败行由发送链路在 `onComplete` 之前落库，故失败轮必然排在最后一条 user 之后；
/// 正常轮不产生该类型行。无 user 行（空会话 / 历史数据）⇒ 视为未失败，交既有
/// 触发口径，不额外造判据。
bool roundEndedInFailure(List<Message> messages) {
  var lastUser = -1;
  for (var i = 0; i < messages.length; i++) {
    if (messages[i].role == 'user') lastUser = i;
  }
  for (var i = lastUser + 1; i < messages.length; i++) {
    if (messages[i].messageType == 'diagnosis_failed') return true;
  }
  return false;
}
