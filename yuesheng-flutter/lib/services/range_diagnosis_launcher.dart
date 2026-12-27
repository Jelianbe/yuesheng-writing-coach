// ─────────────────────────────────────────────────────────────
// range_diagnosis_launcher — 把「@书名 诊断」翻译成一次范围诊断
//
// 这条线此前断在这里：`@《书名》诊断` 走普通聊天，进 prompt 的只有元信息 + 目录 +
// 前 2 章截断预览，静默降级成「拿开头两章冒充全书」。本文件负责把「书 → 范围 →
// run → 逐章跑 → 累加」接起来，**逻辑留在这里，UI 只给两个回调**：
//   · [askRange]：超阈值时问范围（弹 `DiagnosisScopeSheet`），返回 null = 用户放弃；
//   · [onProgress]：每章后推一次进度（chat 页拿去刷累加卡）。
//
// 不在这里做的事（故意的）：
//   · 不写消息气泡、不发老师链 —— 那是 chat 页的事；
//   · 不预估金额 —— `llm_cost.dart` 已裁定不折算金额。
// ─────────────────────────────────────────────────────────────

import '../data/database/database.dart';
import '../data/repositories/chapter_repository.dart';
import 'chapter_diagnosis_service.dart';
import 'diagnosis_run.dart';
import 'diagnosis_scope.dart';
import 'range_diagnosis_progress.dart';
import 'range_diagnosis_runner.dart';
import 'range_diagnosis_summary.dart';

/// 一次启动的结局。
enum RangeLaunchKind {
  /// 这本书没有可诊断的章（空书 / 全空正文）——什么都没做，别谎称已开始。
  nothingToRun,

  /// 用户在确认卡上放弃（或范围不合法）。
  cancelled,

  /// 真跑过一轮（看 outcome 判断完成/失败/停）。
  ran,
}

class RangeLaunchResult {
  final RangeLaunchKind kind;
  final DiagnosisScope? scope;
  final RangeRunOutcome? outcome;
  final RangeDiagnosisSummary? summary;

  const RangeLaunchResult({
    required this.kind,
    this.scope,
    this.outcome,
    this.summary,
  });

  bool get isRan => kind == RangeLaunchKind.ran;
}

/// 问范围：给默认范围（整本），用户可改起止；返回 null = 放弃。
typedef RangeAsk =
    Future<({int fromNo, int toNo})?> Function(DiagnosisScope defaultScope);

/// 用户这句话是不是在下「整本书诊断」这条命令。
///
/// 只认**整句就是命令**（去空白后 ≤12 字且命中固定说法），不做关键词包含——
/// 否则「这段诊断说得对吗」也会被劫走。宁可不接管（走普通聊天），也不误抢。
bool isRangeDiagnosisCommand(String raw) {
  final text = raw.replaceAll(RegExp(r'\s+'), '').trim();
  if (text.isEmpty || text.length > 12) return false;
  return const {
    '诊断',
    '诊断全书',
    '诊断这本书',
    '诊断整本',
    '全书诊断',
    '整本诊断',
    '看全书',
  }.contains(text);
}

class RangeDiagnosisLauncher {
  final AppDatabase db;
  final DiagnosisRunStore store;
  final ChapterDiagnosisService service;

  RangeDiagnosisLauncher({
    required this.db,
    required this.store,
    required this.service,
  });

  /// 从「一本书」启动一轮范围诊断。
  ///
  /// [shouldStop] 每章后问一次（用户按停）；[onProgress] 推进度。
  Future<RangeLaunchResult> launch({
    required String sessionId,
    required String manuscriptId,
    required RangeAsk askRange,
    bool Function()? shouldStop,
    void Function(RangeDiagnosisProgress)? onProgress,
  }) async {
    final ordered = await _scopeChaptersOf(manuscriptId);
    if (ordered.isEmpty) {
      return const RangeLaunchResult(kind: RangeLaunchKind.nothingToRun);
    }
    final whole = resolveScope(
      manuscriptId: manuscriptId,
      ordered: ordered,
      fromNo: 1,
      toNo: ordered.length,
    );
    if (whole == null) {
      return const RangeLaunchResult(kind: RangeLaunchKind.nothingToRun);
    }
    final chosen = await _choose(whole, ordered, askRange);
    if (chosen == null) {
      return const RangeLaunchResult(kind: RangeLaunchKind.cancelled);
    }
    return _run(chosen, sessionId, shouldStop, onProgress);
  }

  /// 建 run → 落盘 → 逐章跑 → 收尾算累加。
  Future<RangeLaunchResult> _run(
    DiagnosisScope chosen,
    String sessionId,
    bool Function()? shouldStop,
    void Function(RangeDiagnosisProgress)? onProgress,
  ) async {
    final run = DiagnosisRun(
      sessionId: sessionId,
      manuscriptId: chosen.manuscriptId,
      chapterIds: chosen.chapterIds,
      fromNo: chosen.fromNo,
      toNo: chosen.toNo,
    );
    await store.save(run);

    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: (chapterId) => _diagnoseOne(chapterId, sessionId),
    );
    final outcome = await coord.run(
      run,
      shouldStop: shouldStop,
      onProgress: onProgress,
    );
    return RangeLaunchResult(
      kind: RangeLaunchKind.ran,
      scope: chosen,
      outcome: outcome,
      summary: await buildRangeDiagnosisSummary(db: db, run: outcome.run),
    );
  }

  /// 免打扰线内直接全书；超线才问。用户填的起止若非法（resolveScope 返 null），
  /// 按放弃处理——绝不偷偷退回「前几章」。
  Future<DiagnosisScope?> _choose(
    DiagnosisScope whole,
    List<ScopeChapter> ordered,
    RangeAsk askRange,
  ) async {
    if (!needsScopeConfirm(whole)) return whole;
    final picked = await askRange(whole);
    if (picked == null) return null;
    return resolveScope(
      manuscriptId: whole.manuscriptId,
      ordered: ordered,
      fromNo: picked.fromNo,
      toNo: picked.toNo,
    );
  }

  /// 单章诊断：范围跑批时不往聊天消息里写增量（onDelta 不传）。
  Future<void> _diagnoseOne(String chapterId, String sessionId) async {
    final chapter = await ChapterRepository(db).getChapter(chapterId);
    if (chapter == null) {
      throw StateError('章节不存在：$chapterId');
    }
    await service.diagnose(chapter: chapter, sessionId: sessionId);
  }

  /// 书内可诊断章（按阅读序）。空正文的章不进范围——诊断它只会白花一次调用。
  Future<List<ScopeChapter>> _scopeChaptersOf(String manuscriptId) async {
    final chapters = await ChapterRepository(db).listChapters(manuscriptId);
    return [
      for (final ch in chapters)
        if (ch.content.trim().isNotEmpty)
          ScopeChapter(
            id: ch.id,
            title: ch.title,
            words: ch.content.trim().length,
          ),
    ];
  }
}
