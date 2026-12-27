// ─────────────────────────────────────────────────────────────
// work_import_service — 作品导入链路服务
// 真源：yuesheng-android/src/components/reference/WorkImportModal.tsx
//
// 职责（对应 RN handlePickFile → handleCreateWork 流程）：
//   1. importFromFile：选文件 → 读内容 → 解析 → 入库
//   2. importFromText：粘贴文本 → 解析 → 入库
//   3. importWork：事务内建稿件 + 逐章建章节 + 建主引用
// ─────────────────────────────────────────────────────────────

import '../contracts/reference_capability.dart';
import '../data/database/database.dart';
import '../data/repositories/chapter_repository.dart';
import '../data/repositories/manuscript_repository.dart';
import '../data/repositories/volume_repository.dart';
import 'file_parser.dart';

/// 导入结果（对齐 RN onUploadComplete 的 meta 参数）
class WorkImportResult {
  final String title;
  final String manuscriptId;
  final String firstChapterId;

  /// 首章标题（2026-12-27）：导入成功弹层要把诊断目标**说出来**
  /// （「诊断《第一章》」），不能再让用户对着「立即诊断」猜落在哪一章。
  final String firstChapterTitle;
  final int chapterCount;
  final int totalWords;

  const WorkImportResult({
    required this.title,
    required this.manuscriptId,
    required this.firstChapterId,
    this.firstChapterTitle = '',
    required this.chapterCount,
    required this.totalWords,
  });
}

/// 作品导入服务：把本地文件 / 粘贴文本解析成稿件入库，并挂到会话引用
class WorkImportService {
  final AppDatabase _db;
  final ManuscriptRepository _manuscriptRepo;
  final ChapterRepository _chapterRepo;
  final VolumeRepository _volumeRepo;
  final ReferenceCapability _referenceRepo;

  WorkImportService(
    this._db,
    this._manuscriptRepo,
    this._chapterRepo,
    this._referenceRepo,
    this._volumeRepo,
  );

  /// 从本地文件导入（对齐 RN handlePickFile）。
  /// 用户取消选择返回 null；读取/解析/入库异常向上抛，由调用方提示。
  Future<WorkImportResult?> importFromFile({required String sessionId}) async {
    final picked = await pickFile();
    if (picked == null) return null;
    return importPicked(picked, sessionId: sessionId);
  }

  /// C147：仅选文件（不解析/不导入）——WorkImportSheet 据此先判图片分叉，
  /// 图片走 image_attachment 链，其余文本再交 [importPicked]。取消返回 null。
  Future<PickedDocument?> pickFile() => pickDocument();

  /// 对已选中的文本文件执行解析→入库（C147：pick/import 拆分后的共用下半段）。
  Future<WorkImportResult> importPicked(
    PickedDocument picked, {
    String? sessionId,
  }) async {
    final content = await decodeFileBytes(picked.bytes, fileName: picked.name);
    final parsed = parseDocument(content, picked.name);
    return importWork(sessionId: sessionId, parsed: parsed);
  }

  /// 从粘贴文本导入（对齐 RN handlePasteConfirm）
  Future<WorkImportResult> importFromText({
    required String sessionId,
    required String text,
    String name = '粘贴文本',
  }) async {
    final parsed = parseDocument(text, name);
    return importWork(sessionId: sessionId, parsed: parsed);
  }

  /// 从本地文件导入书籍（批次 35：书架新建场景，无会话上下文，不建引用）
  /// 用户取消选择返回 null；读取/解析/入库异常向上抛，由调用方提示。
  Future<WorkImportResult?> importBookFromFile() async {
    final picked = await pickDocument();
    if (picked == null) return null;
    final content = await decodeFileBytes(picked.bytes, fileName: picked.name);
    final parsed = parseDocument(content, picked.name);
    return importWork(sessionId: null, parsed: parsed);
  }

  /// 按卷标题取卷 id（缓存复用同一卷；null/空 = 未分卷，返回 ''）
  Future<String> _volumeIdFor(
    String manuscriptId,
    String? volumeTitle,
    Map<String, String> cache,
  ) async {
    if (volumeTitle == null || volumeTitle.isEmpty) return '';
    var id = cache[volumeTitle];
    if (id == null) {
      id = await _volumeRepo.createVolume(manuscriptId, title: volumeTitle);
      cache[volumeTitle] = id;
    }
    return id;
  }

  /// 核心：事务内建稿件 + 逐章建章节（对齐 RN handleCreateWork）
  /// sessionId 非空时设第一章为主引用（对话页导入）；null（书架导入）不建引用。
  /// 任一环节失败整体回滚，不留半成品稿件。
  Future<WorkImportResult> importWork({
    String? sessionId,
    required ParsedFile parsed,
  }) async {
    if (parsed.chapters.isEmpty) throw StateError('未识别到有效章节内容');
    return _db.transaction(() async {
      final manuscriptId = await _manuscriptRepo.createManuscript(
        title: parsed.title,
        description: '从文件导入的作品（${parsed.chapters.length}章）',
        genre: parsed.genre,
      );
      // FIX-3：按 volumeTitle 建卷挂卷（同卷复用缓存；null = 未分卷）
      final volumeIdsByTitle = <String, String>{};
      var firstChapterId = '';
      for (var i = 0; i < parsed.chapters.length; i++) {
        final ch = parsed.chapters[i];
        final volumeId = await _volumeIdFor(
          manuscriptId,
          ch.volumeTitle,
          volumeIdsByTitle,
        );
        final chapterId = await _chapterRepo.createChapter(
          manuscriptId,
          title: ch.title,
          content: ch.content,
          sortOrder: i, // C116-B2：导入/手动/批量三路统一 0 基（旧导入稿仍 1-based，展示按序位归一不出错）
          volumeId: volumeId.isEmpty ? null : volumeId,
        );
        if (i == 0) firstChapterId = chapterId;
      }
      if (firstChapterId.isNotEmpty && sessionId != null) {
        await _bindFirstChapter(sessionId, firstChapterId);
      }
      return WorkImportResult(
        title: parsed.title,
        manuscriptId: manuscriptId,
        firstChapterId: firstChapterId,
        firstChapterTitle: parsed.chapters.first.title,
        chapterCount: parsed.chapters.length,
        totalWords: parsed.chapters.fold<int>(
          0,
          (sum, ch) => sum + ch.content.length,
        ),
      );
    });
  }

  /// 对话页导入：第一章设为主引用（书架导入 sessionId 为 null，不建引用）。
  Future<void> _bindFirstChapter(String sessionId, String chapterId) =>
      _referenceRepo.addReference(
        sessionId,
        'chapter',
        chapterId,
        isPrimary: true,
      );
}
