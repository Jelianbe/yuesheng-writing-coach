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

import 'package:drift/drift.dart' show Variable;

import '../data/database/database.dart';
import '../data/repositories/chapter_repository.dart';
import 'chapter_diagnosis_service.dart';
import 'diagnosis_fingerprint.dart' show buildDiagnosisFingerprint;
import 'diagnosis_run.dart';
import 'diagnosis_run_stale.dart';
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

/// 一条「诊断」命令的解析结果：`chapterNo == null` ⇒ 整本，非空 ⇒ 只诊断该章。
class RangeDiagnosisCommand {
  final int? chapterNo;

  const RangeDiagnosisCommand({this.chapterNo});

  bool get isWholeBook => chapterNo == null;
}

/// 整本诊断的说法（归一化后精确匹配）。
const _kWholeBookCommands = {
  '诊断',
  '诊断全书',
  '诊断这本书',
  '诊断整本',
  '诊断整本书',
  '全书诊断',
  '整本诊断',
  '看全书',
};

/// 用户这句话是不是在下「诊断」这条命令（整本或指定章）。
///
/// 只认**整句就是命令**（去 @、去客套后命中固定说法或「诊断第N章」），
/// 不做关键词包含——「这段诊断说得对吗」永远不接管。宁可不接管，也不误抢。
bool isRangeDiagnosisCommand(String raw) =>
    parseRangeDiagnosisCommand(raw) != null;

/// 解析「诊断」类命令；不是命令返回 null。
RangeDiagnosisCommand? parseRangeDiagnosisCommand(String raw) {
  final text = _normalizeCommandText(raw);
  if (text.isEmpty || text.length > 14) return null;
  if (_kWholeBookCommands.contains(text)) return const RangeDiagnosisCommand();
  final m = RegExp(r'^诊断第?([0-9]{1,3}|[一二三四五六七八九十两]{1,4})章$').firstMatch(text);
  if (m == null) return null;
  final no = _parseChapterNo(m.group(1)!);
  return no == null || no < 1 ? null : RangeDiagnosisCommand(chapterNo: no);
}

/// 归一化：剥 @《…》引用、空白、客套前后缀与「一下」（「帮我诊断一下第三章」→「诊断第三章」）。
String _normalizeCommandText(String raw) {
  var t = raw
      .replaceAll(RegExp(r'@《[^》]*》'), '')
      .replaceAll(RegExp(r'\s+'), '')
      .trim();
  for (final p in const ['帮我', '请你', '请', '麻烦', '帮忙']) {
    if (t.startsWith(p)) {
      t = t.substring(p.length);
      break;
    }
  }
  t = t.replaceAll('一下', '');
  for (final s in const ['吧', '谢谢', '呗']) {
    if (t.endsWith(s)) t = t.substring(0, t.length - s.length);
  }
  return t;
}

/// 「2」「二」「十二」「二十」→ 数字；认不出返回 null。
int? _parseChapterNo(String token) {
  final n = int.tryParse(token);
  if (n != null) return n;
  const digits = {
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (token == '十') return 10;
  final idx = token.indexOf('十');
  if (idx < 0) return digits[token];
  final tens = idx == 0 ? 1 : digits[token.substring(0, idx)];
  final rest = token.substring(idx + 1);
  final ones = rest.isEmpty ? 0 : digits[rest];
  if (tens == null || ones == null) return null;
  return tens * 10 + ones;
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
  /// [onlyChapterId] 非空时只诊断指定那一章（如 `@第一章_2 诊断`），不弹整本范围确认；
  /// 该章不存在或无正文 ⇒ nothingToRun，绝不偷偷退回整本。
  /// [shouldStop] 每章后问一次（用户按停）；[onProgress] 推进度。
  Future<RangeLaunchResult> launch({
    required String sessionId,
    required String manuscriptId,
    required RangeAsk askRange,
    String? onlyChapterId,
    bool Function()? shouldStop,
    void Function(RangeDiagnosisProgress)? onProgress,
  }) async {
    final ordered = await _scopeChaptersOf(manuscriptId);
    if (ordered.isEmpty) {
      return const RangeLaunchResult(kind: RangeLaunchKind.nothingToRun);
    }
    if (onlyChapterId != null) {
      final single = _singleScope(manuscriptId, ordered, onlyChapterId);
      if (single == null) {
        return const RangeLaunchResult(kind: RangeLaunchKind.nothingToRun);
      }
      return _run(single, sessionId, shouldStop, onProgress);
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
    final run = await _resumeOrNew(chosen, sessionId);
    await store.save(run);

    final coord = RangeDiagnosisCoordinator(
      db: db,
      store: store,
      diagnoseChapter: (chapterId) => _diagnoseOne(chapterId, sessionId),
      shortContent: chosen.isShort,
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

  /// 显式单章范围：只在非空正文章列表里定位 chapterId，定位不到返回 null。
  DiagnosisScope? _singleScope(
    String manuscriptId,
    List<ScopeChapter> ordered,
    String chapterId,
  ) {
    final idx = ordered.indexWhere((c) => c.id == chapterId);
    if (idx < 0) return null;
    return resolveScope(
      manuscriptId: manuscriptId,
      ordered: ordered,
      fromNo: idx + 1,
      toNo: idx + 1,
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

  /// 接着上次跑，还是从头建一轮。
  ///
  /// 只有「同一本书 + 同一范围 + 上次是被中断/被叫停」才续跑（用户真按过停，
  /// 或中途失败，已诊断的章不该白花第二次钱）。但**「跑过」不等于「跑的是现在这版正文」**：
  /// 用户停下去改了某一章再来说「诊断」，那章的旧判词已经对不上现在的字，
  /// 必须退回重跑 —— 判据是 `diagnosis_results.chapter_hash` 与当前正文指纹等值。
  Future<DiagnosisRun> _resumeOrNew(
    DiagnosisScope chosen,
    String sessionId,
  ) async {
    final fresh = DiagnosisRun(
      sessionId: sessionId,
      manuscriptId: chosen.manuscriptId,
      chapterIds: chosen.chapterIds,
      fromNo: chosen.fromNo,
      toNo: chosen.toNo,
    );
    final saved = await store.load(sessionId);
    if (saved == null || !_resumable(saved, chosen)) return fresh;
    final resumed = retargetStale(
      run: saved,
      currentHashes: await _currentHashes(chosen),
      diagnosedHashes: await _diagnosedHashes(chosen.chapterIds),
    );
    return resumed.withStatus(DiagnosisRunStatus.running);
  }

  bool _resumable(DiagnosisRun saved, DiagnosisScope chosen) {
    if (saved.status == DiagnosisRunStatus.completed) return false;
    if (saved.status == DiagnosisRunStatus.running) return false; // 上一轮没结束，另起
    if (saved.manuscriptId != chosen.manuscriptId) return false;
    if (saved.fromNo != chosen.fromNo || saved.toNo != chosen.toNo) {
      return false;
    }
    return saved.chapterIds.join(',') == chosen.chapterIds.join(',');
  }

  /// 章 id → 当前正文指纹（**与 `diagnosis_results.chapter_hash` 同一算法**）。
  Future<Map<String, String>> _currentHashes(DiagnosisScope chosen) async {
    final chapters = await ChapterRepository(
      db,
    ).listChapters(chosen.manuscriptId);
    final inScope = chosen.chapterIds.toSet();
    return {
      for (final ch in chapters)
        if (inScope.contains(ch.id))
          ch.id: buildDiagnosisFingerprint(chapterText: ch.content).chapterHash,
    };
  }

  /// 章 id → 上次诊断时记下的指纹（同章多行取**最后一条**；旧行不算）。
  Future<Map<String, String?>> _diagnosedHashes(List<String> chapterIds) async {
    if (chapterIds.isEmpty) return const {};
    final marks = List.filled(chapterIds.length, '?').join(',');
    final rows = await db
        .customSelect(
          'SELECT target_ref_id AS id, chapter_hash AS h FROM diagnosis_results '
          "WHERE target_ref_type = 'chapter' AND status != 'replaced' "
          'AND target_ref_id IN ($marks) ORDER BY timestamp ASC',
          variables: [for (final id in chapterIds) Variable.withString(id)],
        )
        .get();
    return {
      for (final r in rows) r.read<String>('id'): r.readNullable<String>('h'),
    };
  }

  /// 单章诊断：范围跑批时不往聊天消息里写增量（onDelta 不传）。
  ///
  /// 范围跑批强制走分块链（[ChapterDiagnosisService.diagnose] 的 `forceChunked`）；
  /// 若结果仍是教学路线（短文短路），说明这一轮没落下判词——抛错让 runner 走
  /// failed/paused，绝不允许把没诊断的章 markDone 假绿。
  Future<void> _diagnoseOne(String chapterId, String sessionId) async {
    final chapter = await ChapterRepository(db).getChapter(chapterId);
    if (chapter == null) {
      throw StateError('章节不存在：$chapterId');
    }
    final outcome = await service.diagnose(
      chapter: chapter,
      sessionId: sessionId,
      forceChunked: true,
      // 判词显式落在章节上：会话主引用绑的是作品，靠它解析会把三章全记成同一作品行。
      targetRef: (refType: 'chapter', refId: chapter.id),
    );
    if (outcome.route != ChapterDiagnosisRoute.chunked) {
      throw StateError(
        '章节「${chapter.title}」未走分块诊断（route=${outcome.route.name}），'
        '本轮不落下判词',
      );
    }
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
