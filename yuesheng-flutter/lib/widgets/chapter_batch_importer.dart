// ─────────────────────────────────────────────────────────────
// ChapterBatchImporter — 追加章节的批量入库器
//
// 从 AppendChaptersPage._handleConfirm 职责级抽出（R-019 文件级 ≤500 行）：
// 卷解析 + 同卷连续段切分 + 逐段批量入库内聚于此，页面只负责选中集合与 UI 反馈。
//
// 入参用 record 而不是 AppendChapterItem，避免本文件反向依赖页面（防循环依赖）。
// ─────────────────────────────────────────────────────────────

import '../data/repositories/chapter_repository.dart';
import '../data/repositories/volume_repository.dart';

/// 待入库的一段（title + content + 所属卷标题，null = 未分卷）
typedef ChapterImportItem = ({
  String title,
  String content,
  String? volumeTitle,
});

/// 批量入库器：卷解析 + 同卷连续段切分 + 逐段入库
class ChapterBatchImporter {
  final ChapterRepository chapterRepo;
  final VolumeRepository volumeRepo;
  final String manuscriptId;

  /// 已有卷按标题索引，追加同名卷时复用而非新建重复卷
  final Map<String, String> _volumeIdByTitle = {};

  /// 本轮新建的卷，解析时优先于 [_volumeIdByTitle]
  final Map<String, String> _createdVolumeCache = {};

  ChapterBatchImporter({
    required this.chapterRepo,
    required this.volumeRepo,
    required this.manuscriptId,
  });

  /// 拉取已有卷，建立标题 → id 索引
  Future<void> preload() async {
    final existingVolumes = await volumeRepo.listVolumes(manuscriptId);
    for (final v in existingVolumes) {
      _volumeIdByTitle[v.title.trim()] = v.id;
    }
  }

  /// 卷标题 → 卷 id（null / 空 = 未分卷）
  Future<String?> _resolveVolumeId(String? volumeTitle) async {
    if (volumeTitle == null || volumeTitle.trim().isEmpty) return null;
    final key = volumeTitle.trim();
    final cached = _createdVolumeCache[key] ?? _volumeIdByTitle[key];
    if (cached != null) return cached;
    final id = await volumeRepo.createVolume(manuscriptId, title: key);
    _createdVolumeCache[key] = id;
    return id;
  }

  /// 单段入库，返回该段实际入库条数（不是 batch.length）
  Future<int> _flush(
    List<({String title, String content})> batch,
    String? batchVolumeTitle,
  ) async {
    if (batch.isEmpty) return 0;
    final volumeId = await _resolveVolumeId(batchVolumeTitle);
    return chapterRepo.createChaptersBatch(
      manuscriptId,
      batch,
      volumeId: volumeId,
    );
  }

  /// 按 items 顺序切同卷连续段，逐段批量入库后返回累计入库条数。
  /// createChaptersBatch 每次取全局 MAX(sort_order)+1 递增，段间顺序不丢。
  Future<int> import(List<ChapterImportItem> items) async {
    var totalImported = 0;
    var batch = <({String title, String content})>[];
    String? batchVolumeTitle;
    for (final item in items) {
      final vt = item.volumeTitle;
      if (batch.isNotEmpty && vt != batchVolumeTitle) {
        totalImported += await _flush(batch, batchVolumeTitle);
        batch = [];
      }
      batchVolumeTitle = vt;
      batch.add((title: item.title, content: item.content));
    }
    totalImported += await _flush(batch, batchVolumeTitle);
    return totalImported;
  }
}
