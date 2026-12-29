// ─────────────────────────────────────────────────────────────
// diagnosis_run — 一次范围诊断的进度实体（挂 app_state，零迁移）
//
// 舰长裁定（2026-12-27）：run 不做新表，挂在**书级会话**上 —— 代价是一本书
// 同时只跑一个范围诊断，好处是零迁移、可回滚。存 `app_state` 的 KV：
//   key   = `diagnosis_run:<sessionId>`
//   value = DiagnosisRun.toJson()
//
// 为什么要这个实体：诊断结果行（`diagnosis_results`）只记「哪一章诊断过」，
// 不记「这次打算诊断到哪」。没有目标范围就算不出「已读 3/14」，
// 而分母缺失时卡面只能撒谎（详见 `.ai` 回执 2026-12-27 引用体系节）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import '../data/database/database.dart';

/// 一次范围诊断的状态。
enum DiagnosisRunStatus {
  running, // 正在逐章跑
  paused, // 中途失败或用户暂停，已有结果保留
  completed, // 范围内全部跑完
  cancelled, // 用户主动停，已有结果保留
}

/// 一次范围诊断：目标范围 + 已完成章 + 状态。
class DiagnosisRun {
  final String sessionId;
  final String manuscriptId;

  /// 目标范围内全部章 id，**按阅读顺序**。
  final List<String> chapterIds;
  final int fromNo;
  final int toNo;
  final List<String> doneChapterIds;
  final DiagnosisRunStatus status;
  final int updatedAt;

  const DiagnosisRun({
    required this.sessionId,
    required this.manuscriptId,
    required this.chapterIds,
    required this.fromNo,
    required this.toNo,
    this.doneChapterIds = const [],
    this.status = DiagnosisRunStatus.running,
    this.updatedAt = 0,
  });

  int get totalChapters => chapterIds.length;

  int get doneCount => doneChapterIds.length;

  bool get isComplete => totalChapters > 0 && doneCount >= totalChapters;

  /// 还没跑的章（保持阅读顺序，重入时接着跑）。
  List<String> get pendingChapterIds => [
    for (final id in chapterIds)
      if (!doneChapterIds.contains(id)) id,
  ];

  /// 「3/14 章」——进度只认这个，别在别的层另算一份。
  String get progressLabel => '$doneCount/$totalChapters 章';

  /// 单章范围说「第 2 章」，多章才说「第 1–3 章」（不再出现「第 2–2 章」）。
  String get rangeLabel => fromNo == toNo ? '第 $fromNo 章' : '第 $fromNo–$toNo 章';

  DiagnosisRun markDone(String chapterId) => _copy(
    done: [
      ...doneChapterIds,
      if (!doneChapterIds.contains(chapterId)) chapterId,
    ],
    status: null,
  );

  DiagnosisRun withStatus(DiagnosisRunStatus next) =>
      _copy(done: null, status: next);

  /// 用一批章 id **替换**「已完成」（不是追加）。
  /// 唯一用途：正文被改过 ⇒ 把那几章从 done 里摘回去重跑（见 `diagnosis_run_stale.dart`）。
  DiagnosisRun onlyDone(List<String> ids) => _copy(done: ids, status: null);

  DiagnosisRun _copy({List<String>? done, DiagnosisRunStatus? status}) =>
      DiagnosisRun(
        sessionId: sessionId,
        manuscriptId: manuscriptId,
        chapterIds: chapterIds,
        fromNo: fromNo,
        toNo: toNo,
        doneChapterIds: done ?? doneChapterIds,
        status: status ?? this.status,
        updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );

  Map<String, dynamic> toJson() => {
    'sessionId': sessionId,
    'manuscriptId': manuscriptId,
    'chapterIds': chapterIds,
    'fromNo': fromNo,
    'toNo': toNo,
    'doneChapterIds': doneChapterIds,
    'status': status.name,
    'updatedAt': updatedAt,
  };

  /// 解码失败一律返回 null（不造一个「看起来在跑」的假 run）。
  static DiagnosisRun? fromJson(String raw) {
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final sid = map['sessionId'] as String? ?? '';
      final ids = (map['chapterIds'] as List?)?.cast<String>() ?? const [];
      if (sid.isEmpty || ids.isEmpty) return null;
      return DiagnosisRun(
        sessionId: sid,
        manuscriptId: map['manuscriptId'] as String? ?? '',
        chapterIds: ids,
        fromNo: (map['fromNo'] as num?)?.toInt() ?? 1,
        toNo: (map['toNo'] as num?)?.toInt() ?? ids.length,
        doneChapterIds:
            (map['doneChapterIds'] as List?)?.cast<String>() ?? const [],
        status: DiagnosisRunStatus.values.firstWhere(
          (s) => s.name == map['status'],
          orElse: () => DiagnosisRunStatus.paused,
        ),
        updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// run 的读写：`app_state` KV，key 按会话隔离。
class DiagnosisRunStore {
  final AppDatabase db;

  DiagnosisRunStore(this.db);

  static String keyOf(String sessionId) => 'diagnosis_run:$sessionId';

  Future<DiagnosisRun?> load(String sessionId) async {
    final row = await (db.select(
      db.appStates,
    )..where((t) => t.key.equals(keyOf(sessionId)))).getSingleOrNull();
    if (row == null || row.value.isEmpty) return null;
    return DiagnosisRun.fromJson(row.value);
  }

  Future<void> save(DiagnosisRun run) => db
      .into(db.appStates)
      .insertOnConflictUpdate(
        AppStateEntry(
          key: keyOf(run.sessionId),
          value: jsonEncode(run.toJson()),
          updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );

  Future<void> clear(String sessionId) => (db.delete(
    db.appStates,
  )..where((t) => t.key.equals(keyOf(sessionId)))).go();
}

/// 冷启动 / 切会话恢复一次跑批的结果。
///
/// [interrupted] = 库里停在 `running` 但本机已没有存活跑批任务（杀进程 / 重启）：
/// 它不会被当成还在跑，降级为 `paused`（可继续未完成章）并落盘，导出不再报假 running。
typedef RestoredRun = ({DiagnosisRun run, bool interrupted});

Future<RestoredRun?> recoverRunForSession(
  DiagnosisRunStore store,
  String sessionId,
) async {
  final loaded = await store.load(sessionId);
  if (loaded == null) return null;
  if (loaded.status != DiagnosisRunStatus.running) {
    return (run: loaded, interrupted: false);
  }
  final paused = loaded.withStatus(DiagnosisRunStatus.paused);
  await store.save(paused);
  return (run: paused, interrupted: true);
}
