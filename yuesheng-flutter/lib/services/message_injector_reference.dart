// ─────────────────────────────────────────────────────────────
// message_injector_reference — 引用锚定注入支（C1-5 第 3 批下沉）
//
// 从 message_injector.dart 逐字位移：会话引用原始记录加载、引用项转换、
// 主引用选择、resolver 三角预载缓存，以及 A-3 N+1 消除的批量预载
// （章节 / 素材文件 / 作品 / 卷四类独立 try/catch）。本批只改文件边界：
// 不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/volume_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show
        ChapterBrief,
        ManuscriptDetail,
        ReferenceItem,
        ReferenceResolvers,
        VolumeDetail,
        buildReferencesContext;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// 引用锚定持有者：接收编排器注入的仓储，承载引用段装配与详情预载缓存。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class ReferenceInjectionSupport {
  final ReferenceCapability _referenceRepo;
  final ChapterRepository _chapterRepo;
  final ManuscriptRepository _manuscriptRepo;
  final VolumeRepository? _volumeRepo;

  /// 引用详情预载缓存（每次 injectReferences 调用前预加载，调用后清空）
  /// A-3 N+1 消除的产物：单次 `WHERE id IN(...)` 批量取全，
  /// 因 buildReferencesContext 是同步函数需要同步缓存访问
  final Map<String, AttachedFileRow> _cachedAttachedFiles = {};
  final Map<String, ChapterBrief> _cachedChapters = {};
  final Map<String, ManuscriptDetail> _cachedManuscripts = {};

  /// 卷引用缓存（方案2b：卷结构信息注入）
  final Map<String, VolumeDetail> _cachedVolumes = {};

  ReferenceInjectionSupport({
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    required ManuscriptRepository manuscriptRepo,
    VolumeRepository? volumeRepo,
  }) : _referenceRepo = referenceRepo,
       _chapterRepo = chapterRepo,
       _manuscriptRepo = manuscriptRepo,
       _volumeRepo = volumeRepo;

  /// 5.1 引用内容注入（含 K-8 合并的 _preloadReferenceDetails）。
  ///
  /// 返回 primaryRef（5.2 附属文件注入推导 manuscriptId）+ chapterContent
  Future<({ReferenceItem? primaryRef, String? chapterContent})>
  injectReferences({
    required String sessionId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    final refs = await _loadReferencedItems(sessionId);
    if (refs.isEmpty) return (primaryRef: null, chapterContent: null);

    final referenceItems = refs.map(_toReferenceItem).toList();
    final primaryRef = _pickPrimaryRef(referenceItems);

    await _preloadReferenceDetails(refs: refs);
    final referencesContext = buildReferencesContext(
      referenceItems,
      resolvers: _buildReferenceResolvers(),
    );
    if (referencesContext.isNotEmpty) {
      markStage(BudgetStageNames.references);
      messages.add(ChatMessage(role: 'system', content: referencesContext));
    }
    // 取值必须在 _clearReferenceCaches() 之前：缓存清空后取不到章正文。
    // 仅主引用为 chapter 类、批量预载命中、正文 trim 非空时返回正文；
    // manuscript / file / volume 引用、章节已删、正文空白 ⇒ 仍 null。
    final cachedChapter = primaryRef?.refType == 'chapter'
        ? _cachedChapters[primaryRef!.refId]
        : null;
    final chapterContent =
        cachedChapter == null || cachedChapter.content.trim().isEmpty
        ? null
        : cachedChapter.content;
    _clearReferenceCaches();
    return (primaryRef: primaryRef, chapterContent: chapterContent);
  }

  /// 5.1：加载会话引用原始记录
  Future<List<ReferencedItem>> _loadReferencedItems(String sessionId) async {
    try {
      final refs = await _referenceRepo.listReferences(sessionId);
      return refs;
    } catch (e, st) {
      _logSafeRun('引用列表加载失败不阻断主流程', e, st);
      return const [];
    }
  }

  /// ReferencedItem → ReferenceItem（chat_context_builder 入参类型）
  ReferenceItem _toReferenceItem(ReferencedItem r) {
    return ReferenceItem(
      refType: r.refType,
      refId: r.refId,
      title: r.title,
      isPrimary: r.isPrimary,
      manuscriptId: r.manuscriptId,
      excerptRange: r.excerptRange,
    );
  }

  /// 主引用选择（isPrimary == 1 优先，回退首条）
  ReferenceItem? _pickPrimaryRef(List<ReferenceItem> items) {
    if (items.isEmpty) return null;
    return items.firstWhere((r) => r.isPrimary == 1, orElse: () => items.first);
  }

  /// 同步访问预载缓存的 resolver 三角
  ReferenceResolvers _buildReferenceResolvers() {
    return ReferenceResolvers(
      fileResolver: (fileId) => _cachedAttachedFiles[fileId],
      chapterResolver: (chapterId) => _cachedChapters[chapterId],
      manuscriptResolver: (manuscriptId) => _cachedManuscripts[manuscriptId],
      volumeResolver: (volumeId) => _cachedVolumes[volumeId],
    );
  }

  void _clearReferenceCaches() {
    _cachedAttachedFiles.clear();
    _cachedChapters.clear();
    _cachedManuscripts.clear();
    _cachedVolumes.clear();
  }

  /// A-3 N+1 消除：单次 `WHERE id IN(...)` 批量取全
  /// 按 refType 分 3 类，每类独立 try/catch 保留「单类失败不阻断」语义
  Future<void> _preloadReferenceDetails({
    required List<ReferencedItem> refs,
  }) async {
    if (refs.isEmpty) return;
    final chapterIds = <String>[];
    final manuscriptIds = <String>[];
    final fileIds = <String>[];
    final volumeRefs = <ReferencedItem>[];
    for (final ref in refs) {
      switch (ref.refType) {
        case 'chapter':
          chapterIds.add(ref.refId);
        case 'manuscript':
          manuscriptIds.add(ref.refId);
        case 'file':
          fileIds.add(ref.refId);
        case 'volume':
          volumeRefs.add(ref);
      }
    }
    await _preloadChapters(chapterIds);
    await _preloadAttachedFiles(fileIds);
    await _preloadManuscripts(manuscriptIds);
    await _preloadVolumes(volumeRefs);
  }

  /// 章节引用：单次 `WHERE id IN(...)` 取全
  Future<void> _preloadChapters(List<String> chapterIds) async {
    if (chapterIds.isEmpty) return;
    try {
      final chapters = await _chapterRepo.getChaptersByIds(chapterIds);
      for (final ch in chapters) {
        _cachedChapters[ch.id] = ChapterBrief(
          id: ch.id,
          title: ch.title,
          wordCount: ch.wordCount,
          sortOrder: ch.sortOrder,
          content: ch.content,
        );
      }
    } catch (e, st) {
      _logSafeRun('章节批量加载失败不阻断整体', e, st);
    }
  }

  /// 素材文件引用：单次 `WHERE id IN(...)` 取全
  Future<void> _preloadAttachedFiles(List<String> fileIds) async {
    if (fileIds.isEmpty) return;
    try {
      final files = await _referenceRepo.getAttachedFilesByIds(fileIds);
      for (final f in files) {
        _cachedAttachedFiles[f.id] = f;
      }
    } catch (e, st) {
      _logSafeRun('素材批量加载失败不阻断整体', e, st);
    }
  }

  /// 作品引用：manuscripts + 其章节，2 查询替代 2N
  Future<void> _preloadManuscripts(List<String> manuscriptIds) async {
    if (manuscriptIds.isEmpty) return;
    try {
      final manuscripts = await _manuscriptRepo.getManuscriptsByIds(
        manuscriptIds,
      );
      final msById = {for (final m in manuscripts) m.id: m};
      final chapters = await _chapterRepo.listChaptersForManuscripts(
        manuscriptIds,
      );
      final chaptersByMs = <String, List<ChapterBrief>>{};
      for (final ch in chapters) {
        (chaptersByMs[ch.manuscriptId] ??= []).add(
          ChapterBrief(
            id: ch.id,
            title: ch.title,
            wordCount: ch.wordCount,
            sortOrder: ch.sortOrder,
            content: ch.content,
          ),
        );
      }
      for (final id in manuscriptIds) {
        final m = msById[id];
        if (m == null) continue; // 目标被删，跳过（等价原 if(m==null) continue）
        _cachedManuscripts[id] = ManuscriptDetail(
          genre: m.genre,
          description: m.description,
          chapters: chaptersByMs[id] ?? const [],
        );
      }
    } catch (e, st) {
      _logSafeRun('作品批量加载失败不阻断整体', e, st);
    }
  }

  /// 卷引用：按作品分组取卷 + 卷内章节（方案2b 结构信息，不注入正文）。
  Future<void> _preloadVolumes(List<ReferencedItem> volumeRefs) async {
    final volRepo = _volumeRepo;
    if (volumeRefs.isEmpty || volRepo == null) return;
    try {
      final msIds = volumeRefs
          .map((r) => r.manuscriptId)
          .whereType<String>()
          .toSet()
          .toList();
      final allVolumes = <Volume>[];
      for (final msId in msIds) {
        allVolumes.addAll(await volRepo.listVolumes(msId));
      }
      final chapters = await _chapterRepo.listChaptersForManuscripts(msIds);
      final manuscripts = await _manuscriptRepo.getManuscriptsByIds(msIds);
      final msTitleById = {for (final m in manuscripts) m.id: m.title};
      for (final ref in volumeRefs) {
        final vol = allVolumes.where((v) => v.id == ref.refId).firstOrNull;
        if (vol == null) continue; // 卷已删，跳过
        final volChapters = chapters
            .where((c) => c.volumeId == vol.id)
            .map(
              (c) => ChapterBrief(
                id: c.id,
                title: c.title,
                wordCount: c.wordCount,
                sortOrder: c.sortOrder,
                content: c.content,
              ),
            )
            .toList();
        _cachedVolumes[vol.id] = VolumeDetail(
          title: vol.title,
          manuscriptTitle: msTitleById[ref.manuscriptId] ?? '',
          chapters: volChapters,
        );
      }
    } catch (e, st) {
      _logSafeRun('卷批量加载失败不阻断整体', e, st);
    }
  }
}
