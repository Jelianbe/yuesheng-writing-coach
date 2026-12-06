// ─────────────────────────────────────────────────────────────
// writing_providers — 写作页状态管理
//
// 管理状态：
//   - chapter：当前加载的章节
//   - localContent：编辑器当前内容（编辑中可能与 DB 不一致）
//   - wordCount：由 localContent.length 派生
//   - fontSize / lineSpacing：编辑器排版设置
//   - isAiPanelOpen：AI 面板展开状态
//   - lastSavedAt：上次保存时间（null 表示从未保存）
//   - isLoading / isSaving / error：加载/保存/错误状态
//   - isOffline：当前离线（离线时保存走本地草稿，恢复网络自动同步）
//   - hasDraft：存在未同步的本地草稿（打开章节时若草稿较新 → 提示恢复）
//
// 状态转换：
//   - loadChapter()：从 DB 拉取章节，localContent = chapter.content（含草稿检测）
//   - updateContent(content)：更新 localContent + wordCount
//     （注意：不在此处做 debounce，由 WritingPage 负责调度 saveNow）
//   - saveNow()：写入 DB + 设置 lastSavedAt（离线时改为保存本地草稿）
//   - setOffline(offline)：更新离线状态；离线→在线且有草稿 → 自动同步
//   - restoreDraft() / discardDraft()：草稿恢复/放弃
//   - setFontSize / setLineSpacing：更新排版设置
//   - toggleAiPanel：切换 AI 面板
//   - clearError：清空错误
//
// 数据库通过构造函数注入（遵循 ManuscriptStore 模式）
// ─────────────────────────────────────────────────────────────

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database/database.dart';
import '../config/editor_background_presets.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/chapter_scoped_keys.dart';
import '../services/error_handler.dart';
import 'app_providers.dart';

// 编辑器背景预设 key 真源已迁至 `config/editor_background_presets.dart`
// （2026-09-22 批次 M1：此前本文件与预设表**各定义一遍**同值常量，属重复真源）。
// 预设 key 为 `editorBgPaper` / `editorBgGreen` / `editorBgDark`，经上方 import 引入。

/// 写作页状态（不可变）
class WritingState {
  final Chapter? chapter;
  final String localContent;
  final int wordCount;
  final double fontSize;
  final double lineSpacing;

  /// 批次82：编辑器背景预设（editorBgPaper 等）
  final String editorBackground;

  /// 批次88-4：自动首行缩进（回车换行自动补两格全角空格；默认开）
  final bool indentParagraph;

  /// 批次88-4：段间空行（段落之间自动留空行；默认关）
  final bool blankLineBetween;

  /// 批次96-9：行段聚焦（淡化当前段以外内容；默认关；原 WritingPage 私有字段移入 store）
  final bool focusMode;

  /// 批次96-9：智能标点（输入「自动补全；默认开；原 WritingPage 私有字段移入 store）
  final bool smartPunctOn;

  /// 批次96-9：对话按钮(FAB)可见性（默认显示；原 WritingPage 私有字段移入 store）
  final bool fabVisible;

  /// 批次82：单章写作目标字数（0 = 未设置）
  final int goalWords;
  final bool isAiPanelOpen;
  final DateTime? lastSavedAt;
  final bool isLoading;
  final bool isSaving;

  /// 是否有未落库的编辑（保存成功后复位）。
  ///
  /// 这是「返回确认弹窗」与「dispose 强制保存」的唯一判据：此前用宿主
  /// `_dirty` 布尔，但它只置 true、除「采纳 AI 建议」外**从不复位** ⇒ 每次
  /// 返回都弹「放弃未保存修改」，而 dispose 又强制保存，提示与事实相反。
  final bool isDirty;

  /// 加载/整体错误（触发整页错误视图 + 重试）
  final String? error;

  /// 批次60：保存错误（仅状态条 + SnackBar 提示，不切换整页错误视图）
  final String? saveError;

  /// 入档批次：自动保存已暂停（连续保存失败 >= 3 次后暂停，防重试风暴）
  final bool autosavePaused;
  final bool isOffline;
  final bool hasDraft;
  final bool canUndo;
  final bool canRedo;

  const WritingState({
    this.chapter,
    this.localContent = '',
    this.wordCount = 0,
    this.fontSize = 16.0,
    this.lineSpacing = 1.6,
    // ★ 2026-09-22（批次 M5）：默认由 `editorBgPaper`（米纸）改为 `editorBgAuto`
    //   （跟随主题）。动因：米纸作默认时，全局暗色下编辑器仍是亮羊皮纸
    //   （实测亮底占屏 89%），与「整页已翻暗」观感割裂 —— 舰长裁定此为缺陷。
    //   既有用户若已显式选过预设，其在 `app_state['editor_background']` 的值
    //   不变（本行只影响**从未选过**的新用户与重置路径）。
    this.editorBackground = editorBgAuto,
    this.indentParagraph = true,
    this.blankLineBetween = false,
    this.focusMode = false,
    this.smartPunctOn = true,
    this.fabVisible = true,
    this.goalWords = 0,
    this.isAiPanelOpen = false,
    this.lastSavedAt,
    this.isLoading = true,
    this.isSaving = false,
    this.isDirty = false,
    this.error,
    this.saveError,
    this.autosavePaused = false,
    this.isOffline = false,
    this.hasDraft = false,
    this.canUndo = false,
    this.canRedo = false,
  });

  /// copyWith：error/saveError 通过 clearError/clearSaveError 标志显式清空，
  /// 避免与「设置错误」语义冲突
  WritingState copyWith({
    Chapter? chapter,
    String? localContent,
    int? wordCount,
    double? fontSize,
    double? lineSpacing,
    String? editorBackground,
    bool? indentParagraph,
    bool? blankLineBetween,
    bool? focusMode,
    bool? smartPunctOn,
    bool? fabVisible,
    int? goalWords,
    bool? isAiPanelOpen,
    DateTime? lastSavedAt,
    bool? isLoading,
    bool? isSaving,
    bool? isDirty,
    String? error,
    bool clearError = false,
    String? saveError,
    bool clearSaveError = false,
    bool? autosavePaused,
    bool clearLastSavedAt = false,
    bool? isOffline,
    bool? hasDraft,
    bool? canUndo,
    bool? canRedo,
  }) {
    return WritingState(
      chapter: chapter ?? this.chapter,
      localContent: localContent ?? this.localContent,
      wordCount: wordCount ?? this.wordCount,
      fontSize: fontSize ?? this.fontSize,
      lineSpacing: lineSpacing ?? this.lineSpacing,
      editorBackground: editorBackground ?? this.editorBackground,
      indentParagraph: indentParagraph ?? this.indentParagraph,
      blankLineBetween: blankLineBetween ?? this.blankLineBetween,
      focusMode: focusMode ?? this.focusMode,
      smartPunctOn: smartPunctOn ?? this.smartPunctOn,
      fabVisible: fabVisible ?? this.fabVisible,
      goalWords: goalWords ?? this.goalWords,
      isAiPanelOpen: isAiPanelOpen ?? this.isAiPanelOpen,
      lastSavedAt: clearLastSavedAt ? null : (lastSavedAt ?? this.lastSavedAt),
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      isDirty: isDirty ?? this.isDirty,
      error: clearError ? null : (error ?? this.error),
      saveError: clearSaveError ? null : (saveError ?? this.saveError),
      autosavePaused: autosavePaused ?? this.autosavePaused,
      isOffline: isOffline ?? this.isOffline,
      hasDraft: hasDraft ?? this.hasDraft,
      canUndo: canUndo ?? this.canUndo,
      canRedo: canRedo ?? this.canRedo,
    );
  }
}

/// 写作页状态管理器
///
/// chapterId 作为成员变量；数据库通过构造函数注入。
/// updateContent 不包含 debounce 逻辑——由 WritingPage 负责调度 saveNow。
class WritingStore extends StateNotifier<WritingState> {
  final AppDatabase _db;
  final String chapterId;

  /// 待恢复的草稿（loadChapter 检测到较新草稿时暂存，供 restoreDraft 使用）
  ChapterDraft? _pendingDraft;

  /// 当前编辑器内容（供 UI 在 restoreDraft 后同步 controller）
  String get currentContent => state.localContent;

  /// 批次60：当前保存错误（供 UI 判断；state 为 protected，外部经此读取）
  String? get currentSaveError => state.saveError;

  /// 批次82：下一版快照触发字数阈值（每跨 200 字落一次快照）
  /// 在 loadChapter 播种（避免存量长文首次输入即连拍），saveNow 成功后检查
  int _nextSnapshotWords = AppStateRepository.chapterVersionInterval;

  /// 入档批次：连续保存失败计数（>= 3 暂停自动保存，防重试风暴）
  int _consecutiveSaveFailures = 0;

  // ── 批次91-1：保存 debounce（纯纯写作 300ms 多层保存机制）──
  /// 合并写入窗口：连续输入在 300ms 内只落库一次
  static const Duration saveDebounce = Duration(milliseconds: 300);

  /// 未决保存定时器（scheduleSave 调度，saveNow 执行时取消）
  Timer? _saveTimer;

  /// 是否存在未决的合并保存（写作页 dispose 强制保存判定用）
  bool get hasPendingSave => _saveTimer != null;

  // ── B7 撤销/重做（复刻 RN hooks/useUndoRedo.ts）──
  /// 历史上限。批次「撤销粒度」：原为 10，配合「按内容变化落点」后上调 ——
  /// 每个撤销点只覆盖一小段内容（见 [historyChunk]），10 条能回退的范围过短。
  static const int maxHistory = 100;

  /// 内容变化阈值：自上次提交以来累计改动 ≥ 该字数 ⇒ **立即**落一个撤销点。
  ///
  /// 动因（批次「撤销粒度与光标」）：原实现只在「停输入 [historyDebounce]」
  /// 时提交，连续写几千字不停顿 ⇒ 全程只有 1 个历史点，一次撤销直接回到
  /// 动笔之前。改为按内容变化计点后，单次撤销最多回退约一个阈值，可控。
  static const int historyChunk = 80;

  /// 历史提交 debounce（批次91-2：撤销栈与保存完全独立，1.5s 停输入才提交）
  /// 保留「停输入」这一触发条件（慢速写作时也能及时落点），
  /// 与 [historyChunk] 的「按内容变化」触发并存。
  static const Duration historyDebounce = Duration(milliseconds: 1500);
  final List<_HistoryEntry> _past = [];
  final List<_HistoryEntry> _future = [];

  /// 最近一次已提交的内容及其光标位置（光标随快照一起存，撤销时一并恢复）。
  String _lastCommitted = '';
  int _lastCommittedCaret = 0;

  /// 实时光标位置（由 updateContent 的调用方传入；缺省为文末）。
  int _liveCaret = 0;

  /// 自上次提交以来累计的字符改动量（正负无关，只累计绝对值）。
  int _charsSinceCommit = 0;
  Timer? _historyTimer;

  /// 入档批次：仓库工厂注入点（测试替身用，默认直接构造）
  @visibleForTesting
  final ChapterRepository Function(AppDatabase db) chapterRepoFactory;

  /// 入档批次：AppState 仓库工厂注入点（版本快照失败隔离测试用，默认直接构造）
  @visibleForTesting
  final AppStateRepository Function(AppDatabase db) appStateRepoFactory;

  WritingStore(
    this._db,
    this.chapterId, {
    this.chapterRepoFactory = ChapterRepository.new,
    this.appStateRepoFactory = AppStateRepository.new,
  }) : super(const WritingState());

  @override
  void dispose() {
    // 批次91-1：取消未决的保存定时器（dispose 后 store 已不可用）
    _saveTimer?.cancel();
    _saveTimer = null;
    // B7：取消未决的历史提交定时器，避免 dispose 后回调访问已销毁状态
    _historyTimer?.cancel();
    _historyTimer = null;
    super.dispose();
  }

  /// 批次91-1：调度合并保存（300ms 窗口内多次输入只落库一次）
  /// 由 WritingPage._onContentChanged 调用，替代批次31 的立即 saveNow。
  void scheduleSave() {
    // 入档批次：自动保存暂停期间不调度（手动 saveNow 不受影响）
    if (state.autosavePaused) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDebounce, () {
      _saveTimer = null;
      unawaited(saveNow());
    });
  }

  /// 批次91-1/91-2：取消未决的保存与历史定时器（页面销毁时调用，
  /// 防 dispose 后 timer 回调访问已销毁状态 / 测试 binding 报 pending timer）
  void cancelPendingTimers() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _historyTimer?.cancel();
    _historyTimer = null;
  }

  /// 从 DB 加载章节，localContent = chapter.content
  /// 含草稿检测：草稿 savedAt 晚于章节 updatedAt → 提示恢复；更旧 → 清除
  Future<void> loadChapter() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final repo = ChapterRepository(_db);
      final chapter = await repo.getChapter(chapterId);
      if (chapter == null) {
        state = state.copyWith(isLoading: false, error: '章节不存在: $chapterId');
        return;
      }

      final hasDraft = await _resolvePendingDraft(chapter);

      state = state.copyWith(
        chapter: chapter,
        localContent: chapter.content,
        wordCount: chapter.content.length,
        isLoading: false,
        isDirty: false, // 刚加载 = 与库一致，无未保存改动
        hasDraft: hasDraft,
        clearError: true,
      );
      // B7：加载新章节 → 重置历史栈（对齐 RN useEffect [initialValue]）
      _resetHistory(chapter.content);
      // 批次82：播种版本快照阈值（避免存量长文首次输入即连拍快照）
      _seedSnapshotThreshold(chapter.content.length);
      // 批次82：加载排版设置（字号/行距/背景，用户级持久化）
      await loadEditorSettings();
      // 批次82：加载单章写作目标（章节级持久化）
      await loadGoalWords();
      debugPrint(
        '[WritingStore] loadChapter 成功: chapterId=$chapterId contentLength=${chapter.content.length} hasDraft=$hasDraft',
      );
    } catch (e) {
      debugPrint(
        '[WritingStore] loadChapter 失败: chapterId=$chapterId error=$e',
      );
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// 草稿检测（对齐 RN chapter-editor.tsx#L118-L138）。
  ///
  /// 副作用：命中有效草稿时写入 [_pendingDraft]；草稿已过期（章节已保存更新）
  /// 时清除陈旧草稿。返回本次是否命中有效草稿。
  ///
  /// R-019：由 [loadChapter] 抽出，主流程只保留编排（51 → 25 行）。
  Future<bool> _resolvePendingDraft(Chapter chapter) async {
    final appStateRepo = AppStateRepository(_db);
    final draft = await appStateRepo.getChapterDraft(chapterId);
    if (draft == null) return false;
    if (draft.savedAt > chapter.updatedAt) {
      _pendingDraft = draft;
      return true;
    }
    // 草稿已过期（章节已保存更新）→ 清除陈旧草稿
    await appStateRepo.clearChapterDraft(chapterId);
    return false;
  }

  /// 播种版本快照阈值（批次82）：避免存量长文首次输入即连拍快照。
  void _seedSnapshotThreshold(int contentLength) {
    _nextSnapshotWords =
        (contentLength ~/ AppStateRepository.chapterVersionInterval + 1) *
        AppStateRepository.chapterVersionInterval;
  }

  /// 更新编辑器内容（同步 wordCount）
  ///
  /// 注意：不在此处做 debounce，由 WritingPage 负责调度 saveNow。
  ///
  /// B7（批次「撤销粒度」）：历史点不再只靠「停输入 1.5s」，而是**按内容变化**
  /// 累计 —— 自上次提交累计改动 ≥ [historyChunk] 立即落点，配合停输入 debounce，
  /// 保证连续写作时单次撤销只回退一小段。`caret` 为该内容对应的光标位置
  /// （缺省文末），随快照保存，供撤销后恢复选区。
  void updateContent(String content, {int? caret}) {
    final prev = state.localContent;
    if (content == prev) {
      if (caret != null) _liveCaret = caret.clamp(0, content.length);
      return;
    }
    _liveCaret = (caret ?? content.length).clamp(0, content.length);
    // 任何新编辑都使「重做」失效（重做栈只在撤销后成立）
    _future.clear();
    final delta = (content.length - prev.length).abs();
    _charsSinceCommit += delta == 0 ? 1 : delta;
    state = state.copyWith(
      localContent: content,
      wordCount: content.length,
      isDirty: true,
    );
    if (_charsSinceCommit >= historyChunk) {
      // 跨过内容变化阈值 ⇒ 立即落点（不再等停输入）
      _historyTimer?.cancel();
      _historyTimer = null;
      _pushHistory();
    }
    _updateHistoryFlags();
    _scheduleHistoryPush();
  }

  /// 更新章节标题（批次 36）：DB 即时保存 + state 同步
  /// 对齐 RN chapter-editor handleTitleChange（输入即保存，无防抖）
  Future<void> updateChapterTitle(String title) async {
    final current = state.chapter;
    try {
      final repo = ChapterRepository(_db);
      await repo.updateChapterTitle(chapterId, title);
      if (current != null) {
        // CR-26：改用 copyWith。此前逐字段重建 Chapter 时漏传 volumeId
        // （批次89 新增字段，手写重建点未同步补），导致改标题后章节在 state
        // 中脱离所属卷。copyWith 未指定字段保持原值，杜绝此类漏传复发。
        state = state.copyWith(
          chapter: current.copyWith(
            title: title,
            updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
          ),
        );
      }
      debugPrint(
        '[WritingStore] updateChapterTitle 成功: chapterId=$chapterId title=$title',
      );
    } catch (e) {
      debugPrint(
        '[WritingStore] updateChapterTitle 失败: chapterId=$chapterId error=$e',
      );
      state = state.copyWith(error: e.toString());
    }
  }

  /// B7：调度历史提交（对齐 RN setValue 内 debounce）
  void _scheduleHistoryPush() {
    _historyTimer?.cancel();
    _historyTimer = Timer(historyDebounce, () {
      _pushHistory();
    });
  }

  /// B7：把上次已提交的快照压入过去栈（对齐 RN pushHistory），
  /// 连同其光标位置一起入栈。
  void _pushHistory() {
    final current = _lastCommitted;
    final next = state.localContent;
    // 内容已回到最后提交点 ⇒ 无历史可落；累计量也归零（避免下次提前触发）
    if (next == current) {
      _charsSinceCommit = 0;
      return;
    }
    _past.add(_HistoryEntry(current, _lastCommittedCaret));
    if (_past.length > maxHistory) {
      _past.removeAt(0);
    }
    _future.clear();
    _lastCommitted = next;
    _lastCommittedCaret = _liveCaret;
    _charsSinceCommit = 0;
    _updateHistoryFlags();
  }

  /// B7：立即提交历史（对齐 RN commit）
  void commitHistory() {
    _historyTimer?.cancel();
    _historyTimer = null;
    _pushHistory();
  }

  /// B7：撤销一步。返回撤销后应恢复的光标位置（null = 无可撤销）。
  ///
  /// 批次「撤销粒度与光标」：
  ///   ① 若当前内容与最后提交点不同（存在未提交的小段编辑），先退回该提交点
  ///      —— 单步幅度 = 未提交增量，天然可控，绝不跳到写作起点；
  ///   ② 否则回退到过去栈上一个快照（每个快照间隔已由 [historyChunk] 约束）。
  ///   返回值供调用方把选区恢复到快照对应的光标位置，而不是留在 -1 / 文末。
  int? undo() {
    _historyTimer?.cancel();
    _historyTimer = null;
    final current = state.localContent;
    if (current != _lastCommitted) {
      // 未提交增量：退回最后提交点
      _future.add(_HistoryEntry(current, _liveCaret));
      _liveCaret = _lastCommittedCaret;
      _charsSinceCommit = 0;
      state = state.copyWith(
        localContent: _lastCommitted,
        wordCount: _lastCommitted.length,
        isDirty: true,
      );
      _updateHistoryFlags();
      return _lastCommittedCaret;
    }
    if (_past.isEmpty) return null;
    final prev = _past.removeLast();
    _future.add(_HistoryEntry(_lastCommitted, _lastCommittedCaret));
    _lastCommitted = prev.content;
    _lastCommittedCaret = prev.caret;
    _liveCaret = prev.caret;
    _charsSinceCommit = 0;
    state = state.copyWith(
      localContent: prev.content,
      wordCount: prev.content.length,
      isDirty: true,
    );
    _updateHistoryFlags();
    return prev.caret;
  }

  /// B7：重做一步。返回重做后应恢复的光标位置（null = 无可重做）。
  int? redo() {
    _historyTimer?.cancel();
    _historyTimer = null;
    if (_future.isEmpty) return null;
    final next = _future.removeLast();
    _past.add(_HistoryEntry(_lastCommitted, _lastCommittedCaret));
    if (_past.length > maxHistory) {
      _past.removeAt(0);
    }
    _lastCommitted = next.content;
    _lastCommittedCaret = next.caret;
    _liveCaret = next.caret;
    _charsSinceCommit = 0;
    state = state.copyWith(
      localContent: next.content,
      wordCount: next.content.length,
      isDirty: true,
    );
    _updateHistoryFlags();
    return next.caret;
  }

  /// B7：重置历史栈（对齐 RN reset）
  void _resetHistory(String initial) {
    _historyTimer?.cancel();
    _historyTimer = null;
    _past.clear();
    _future.clear();
    _lastCommitted = initial;
    _lastCommittedCaret = initial.length;
    _liveCaret = initial.length;
    _charsSinceCommit = 0;
    _updateHistoryFlags();
  }

  /// B7：同步撤销/重做可用标志
  void _updateHistoryFlags() {
    state = state.copyWith(
      canUndo: _past.isNotEmpty,
      canRedo: _future.isNotEmpty,
    );
  }

  /// 立即写入 DB，并记录 lastSavedAt
  /// 离线时改为保存本地草稿（对齐 RN scheduleDraftSave）
  /// 批次91-2：保存不再提交撤销历史点（撤销栈独立，由 _scheduleHistoryPush
  /// 1.5s 停输入 debounce 提交）——避免「每次按键即历史点、10 条上限秒耗尽」
  Future<void> saveNow() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    state = state.copyWith(
      isSaving: true,
      clearError: true,
      clearSaveError: true,
    );
    try {
      if (state.isOffline) {
        await _saveDraftOffline();
        return;
      }
      final repo = chapterRepoFactory(_db);
      await repo.saveChapterContent(chapterId, state.localContent);
      // 入档批次：保存成功复位连续失败计数，自动保存恢复
      _consecutiveSaveFailures = 0;
      state = state.copyWith(
        isSaving: false,
        lastSavedAt: DateTime.now(),
        isDirty: false, // 保存成功 ⇒ 与库一致，复位未保存标记
        clearError: true,
        autosavePaused: false,
      );
      // 批次82：跨 200 字边界 → 落版本快照（时光机留痕）
      await _maybeSnapshot();
      debugPrint(
        '[WritingStore] saveNow 成功: chapterId=$chapterId contentLength=${state.localContent.length}',
      );
    } catch (e) {
      debugPrint('[WritingStore] saveNow 失败: chapterId=$chapterId error=$e');
      // 批次60：保存失败计入 error_logs（category=database），供保存失败率观测
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'database',
        message: 'WritingStore.saveNow 失败',
        context: {'chapterId': chapterId, 'error': '$e'},
      );
      // 保存失败只标记 saveError（状态条 + SnackBar 提示），不切换整页错误视图
      // 入档批次：连续失败 >= 3 次暂停自动保存（手动保存不受影响）
      _consecutiveSaveFailures++;
      final paused = _consecutiveSaveFailures >= 3;
      state = state.copyWith(
        isSaving: false,
        saveError: '$e',
        autosavePaused: paused,
      );
    }
  }

  /// 离线分支：正文存为草稿而非直接落库。
  ///
  /// R-019：由 [saveNow] 抽出，主流程只保留在线分支与异常兜底（54 → 32 行）。
  Future<void> _saveDraftOffline() async {
    final appStateRepo = AppStateRepository(_db);
    final title = state.chapter?.title ?? '';
    await appStateRepo.saveChapterDraft(chapterId, title, state.localContent);
    // 离线草稿已本地落盘 ⇒ 同样视为「已保存」（不会丢内容），复位未保存标记
    state = state.copyWith(
      isSaving: false,
      hasDraft: true,
      isDirty: false,
      clearError: true,
    );
    // 批次82：跨 200 字边界 → 落版本快照（离线草稿同样留痕）
    await _maybeSnapshot();
    debugPrint(
      '[WritingStore] saveNow 离线草稿已存: chapterId=$chapterId contentLength=${state.localContent.length}',
    );
  }

  /// 更新离线状态
  /// 离线 → 在线且有草稿 → 自动同步草稿到章节（对齐 RN useEffect [isOffline]）
  Future<void> setOffline(bool offline) async {
    final wasOffline = state.isOffline;
    if (wasOffline == offline) return;
    state = state.copyWith(isOffline: offline);
    if (wasOffline && !offline && state.hasDraft) {
      await syncDraftToChapter();
    }
  }

  /// 恢复草稿内容到编辑器（保留草稿，待下次保存/同步落库）
  void restoreDraft() {
    final draft = _pendingDraft;
    if (draft == null) return;
    state = state.copyWith(
      localContent: draft.content,
      wordCount: draft.content.length,
      hasDraft: true,
      isDirty: true, // 草稿内容尚未落章节表
    );
    // B7：恢复草稿 → 重置历史栈（草稿为新编辑基线）
    _resetHistory(draft.content);
    debugPrint(
      '[WritingStore] 草稿已恢复: chapterId=$chapterId contentLength=${draft.content.length}',
    );
  }

  /// 放弃草稿（清除本地草稿，保留章节原文）
  Future<void> discardDraft() async {
    _pendingDraft = null;
    await AppStateRepository(_db).clearChapterDraft(chapterId);
    state = state.copyWith(hasDraft: false, clearError: true);
    debugPrint('[WritingStore] 草稿已放弃: chapterId=$chapterId');
  }

  /// 同步草稿到章节（写入 DB + 清除草稿）
  /// 对齐 RN syncDraftToChapter
  Future<void> syncDraftToChapter() async {
    if (state.isOffline || !state.hasDraft) return;
    try {
      final repo = chapterRepoFactory(_db);
      await repo.saveChapterContent(chapterId, state.localContent);
      await AppStateRepository(_db).clearChapterDraft(chapterId);
      _pendingDraft = null;
      state = state.copyWith(
        hasDraft: false,
        lastSavedAt: DateTime.now(),
        isDirty: false, // 草稿已同步进章节表
        clearError: true,
      );
      debugPrint(
        '[WritingStore] 草稿已同步到章节: chapterId=$chapterId contentLength=${state.localContent.length}',
      );
    } catch (e) {
      debugPrint('[WritingStore] 草稿同步失败: chapterId=$chapterId error=$e');
    }
  }

  /// 批次82：从 app_state 加载单章写作目标（章节级，0 = 未设置）
  Future<void> loadGoalWords() async {
    try {
      final raw = await AppStateRepository(
        _db,
      ).getValue(chapterGoalKey(chapterId));
      final goal = int.tryParse(raw ?? '') ?? 0;
      state = state.copyWith(goalWords: goal < 0 ? 0 : goal);
    } catch (e, st) {
      // 读取失败沿用当前值（不阻断写作主流程）。CR-31：此前 catch (_) {}
      // 完全无留痕，用户侧表现为「单章目标字数被静默清零」且无法归因。
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: 'loadGoalWords 读取失败，沿用当前值',
        context: {'chapterId': chapterId, 'error': '$e'},
        stack: st.toString(),
      );
    }
  }

  /// 批次82：设置单章写作目标（章节级持久化；0 = 清除目标）
  Future<void> setGoalWords(int goal) async {
    final safe = goal < 0 ? 0 : goal;
    state = state.copyWith(goalWords: safe);
    await AppStateRepository(
      _db,
    ).setValue(chapterGoalKey(chapterId), safe.toString());
  }

  /// 批次82：跨 200 字边界 → 落一章版本快照（时光机留痕）
  /// 仅在 saveNow 成功后调用（快照内容 == 已落库内容）
  Future<void> _maybeSnapshot() async {
    final wc = state.wordCount;
    if (wc < _nextSnapshotWords) return;
    _nextSnapshotWords =
        (wc ~/ AppStateRepository.chapterVersionInterval + 1) *
        AppStateRepository.chapterVersionInterval;
    // A3 修复：版本快照与正文保存解耦——快照只是时光机留痕，正文
    // （在线 saveChapterContent / 离线草稿）已在上一步落库成功。快照抛错
    // 只记日志静默降级，不得冒泡进 saveNow 外层 catch（否则会误报「保存失败」、
    // 连错 3 次错误暂停自动保存）。
    try {
      await appStateRepoFactory(
        _db,
      ).addChapterVersion(chapterId, state.localContent);
      debugPrint('[WritingStore] 版本快照已落: chapterId=$chapterId wordCount=$wc');
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: '版本快照写入失败，正文保存不受影响',
        context: {'chapterId': chapterId, 'error': '$e'},
        stack: st.toString(),
      );
    }
  }

  /// 批次82：时光机恢复版本
  /// 恢复前先把当前内容存为新版本（恢复可逆，不丢当前稿）
  Future<void> restoreVersion(String content) async {
    await AppStateRepository(
      _db,
    ).addChapterVersion(chapterId, state.localContent);
    state = state.copyWith(
      localContent: content,
      wordCount: content.length,
      isDirty: true, // 恢复的版本尚未落章节表
    );
    // B7：恢复版本 → 重置历史栈（版本内容为新编辑基线）
    _resetHistory(content);
    // 从恢复后的字数重新播种快照阈值
    _nextSnapshotWords =
        (content.length ~/ AppStateRepository.chapterVersionInterval + 1) *
        AppStateRepository.chapterVersionInterval;
    debugPrint(
      '[WritingStore] 版本已恢复: chapterId=$chapterId contentLength=${content.length}',
    );
  }

  /// 更新字号（内存态，即时预览；持久化见 persistEditorSettings）
  void setFontSize(double fontSize) {
    state = state.copyWith(fontSize: fontSize);
  }

  /// 更新行距（内存态，即时预览；持久化见 persistEditorSettings）
  void setLineSpacing(double lineSpacing) {
    state = state.copyWith(lineSpacing: lineSpacing);
  }

  /// 更新编辑器背景预设（批次82；内存态，即时预览）
  void setEditorBackground(String background) {
    state = state.copyWith(editorBackground: background);
  }

  /// 批次88-4：更新自动首行缩进（内存态，即时生效）
  void setIndentParagraph(bool on) {
    state = state.copyWith(indentParagraph: on);
  }

  /// 批次88-4：更新段间空行（内存态，即时生效）
  void setBlankLineBetween(bool on) {
    state = state.copyWith(blankLineBetween: on);
  }

  /// 批次96-9：更新行段聚焦开关（内存态，即时生效；持久化见 persistEditorSettings）
  void setFocusMode(bool on) {
    state = state.copyWith(focusMode: on);
  }

  /// 批次96-9：更新智能标点开关（内存态，即时生效）
  void setSmartPunctOn(bool on) {
    state = state.copyWith(smartPunctOn: on);
  }

  /// 批次96-9：更新对话按钮(FAB)可见性（内存态，即时生效）
  void setFabVisible(bool on) {
    state = state.copyWith(fabVisible: on);
  }

  /// 批次82：从 app_state 加载排版设置（用户级，跨章节生效）
  Future<void> loadEditorSettings() async {
    try {
      final repo = AppStateRepository(_db);
      final fontSize =
          double.tryParse(await repo.getValue('editor_font_size') ?? '') ??
          state.fontSize;
      final lineSpacing =
          double.tryParse(await repo.getValue('editor_line_spacing') ?? '') ??
          state.lineSpacing;
      final background =
          await repo.getValue('editor_background') ?? state.editorBackground;
      // 批次88-4：段落格式开关（默认缩进开 / 空行关）
      final indent = await repo.getValue('editor_indent_paragraph');
      final blankLine = await repo.getValue('editor_blank_line');
      // 批次96-9：三个开关从 WritingPage 私有字段移入 store（复用现有持久化 key）
      final focusRaw = await repo.getValue('editor_focus_mode');
      final smartPunct = await repo.getSmartPunctuationEnabled();
      final fabVisible = await repo.getFabVisible();
      // 合法性护栏：防脏数据越界
      state = state.copyWith(
        fontSize: fontSize >= 12 && fontSize <= 30 ? fontSize : state.fontSize,
        lineSpacing: lineSpacing >= 1.0 && lineSpacing <= 3.0
            ? lineSpacing
            : state.lineSpacing,
        editorBackground: background,
        indentParagraph: indent == null || indent == '1',
        blankLineBetween: blankLine == '1',
        focusMode: focusRaw == '1',
        smartPunctOn: smartPunct,
        fabVisible: fabVisible,
      );
    } catch (e, st) {
      // 读取失败沿用默认/当前值（不阻断写作主流程）。CR-31：同上，此前
      // catch (_) {} 使「排版设置被静默重置」不可归因。
      ErrorHandler.instance.captureError(
        level: 'warn',
        category: 'database',
        message: 'loadEditorSettings 读取失败，沿用默认值',
        context: {'chapterId': chapterId, 'error': '$e'},
        stack: st.toString(),
      );
    }
  }

  /// 批次82：持久化排版设置到 app_state（用户级，跨章节生效）
  Future<void> persistEditorSettings() async {
    final repo = AppStateRepository(_db);
    await repo.setValue('editor_font_size', state.fontSize.toString());
    await repo.setValue('editor_line_spacing', state.lineSpacing.toString());
    await repo.setValue('editor_background', state.editorBackground);
    // 批次88-4：段落格式开关
    await repo.setValue(
      'editor_indent_paragraph',
      state.indentParagraph ? '1' : '0',
    );
    await repo.setValue(
      'editor_blank_line',
      state.blankLineBetween ? '1' : '0',
    );
    // 批次96-9：三个开关持久化（复用现有 key，向后兼容存量用户数据）
    await repo.setValue('editor_focus_mode', state.focusMode ? '1' : '0');
    await repo.setSmartPunctuationEnabled(state.smartPunctOn);
    await repo.setFabVisible(state.fabVisible);
  }

  /// 切换 AI 面板展开状态
  void toggleAiPanel() {
    state = state.copyWith(isAiPanelOpen: !state.isAiPanelOpen);
  }

  /// 清除错误
  void clearError() {
    state = state.copyWith(clearError: true);
  }
}

/// 撤销历史快照：内容 + 该内容对应的光标位置。
///
/// 光标随快照一起保存，撤销/重做后恢复选区 —— 否则 `controller.text =` 会把
/// 选区清成 -1，随后点标点栏会插入到文末（本案的原始缺陷）。
class _HistoryEntry {
  final String content;
  final int caret;
  const _HistoryEntry(this.content, this.caret);
}

/// family provider：每个 chapterId 一个独立的 WritingStore 实例
final writingStoreProvider =
    StateNotifierProvider.family<WritingStore, WritingState, String>((
      ref,
      chapterId,
    ) {
      final db = ref.watch(appDatabaseProvider);
      return WritingStore(db, chapterId);
    });
