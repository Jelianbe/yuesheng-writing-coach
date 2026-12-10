// ─────────────────────────────────────────────────────────────
// VolumeRepository — 卷 DAO（批次89 卷分组）
// 卷是作品下章节的顶层分组（第一卷/第二卷…），卷内章节顺序仍由
// chapters.sort_order 决定（同卷内连续）。
// 设计：
//   - volume_id 可空 = 章节「未分卷」（兼容存量章节）
//   - 删卷时外键 ON DELETE SET NULL → 卷内章节自动回「未分卷」
// ─────────────────────────────────────────────────────────────

import 'package:drift/drift.dart';
import '../../services/fact_stale_service.dart';
import '../database/database.dart';
import '../database/utils.dart';
import '../../utils/chapter_title.dart';
import 'repository_write_guard.dart';

class VolumeRepository {
  final AppDatabase _db;
  VolumeRepository(this._db);

  /// 创建卷（title 空则自动命名「第一卷/第二卷…」），返回 id
  ///
  /// T-20261210-04 约束路线（舰长 2026-12-10 裁）：
  ///   - 整个「查重 + 定序 + 落库」在**同一事务**内完成，并发建卷不再各自读到
  ///     旧 MAX(sort_order) 而撞号（H6-B：并发两次不带 title ⇒ 双「第一卷」）；
  ///   - 显式 title 命中同作品同名卷 ⇒ **复用已有卷 id**，不再插一行（H6-A：
  ///     连建两次 '第二卷' ⇒ 两行同名卷）。
  /// 不做 UNIQUE 迁移：存量「同名卷」的消歧是产品决策，不是工程决策。
  Future<String> createVolume(
    String manuscriptId, {
    String? title,
    int? sortOrder,
  }) => guardRepoWrite('volume', 'createVolume', () async {
    return _db.transaction(() async {
      final id = generateUuid();
      final now = nowSec();
      final trimmed = title?.trim();
      // 查重复用：只对调用方显式给了标题的路径生效（自动命名由 order 定序保证不重）。
      if (trimmed != null && trimmed.isNotEmpty) {
        final existing =
            await (_db.select(_db.volumes)
                  ..where(
                    (t) =>
                        t.manuscriptId.equals(manuscriptId) &
                        t.title.equals(trimmed),
                  )
                  ..limit(1))
                .getSingleOrNull();
        if (existing != null) return existing.id;
      }
      int order = sortOrder ?? 0;
      if (sortOrder == null) {
        final maxOrder =
            await (_db.selectOnly(_db.volumes)
                  ..addColumns([_db.volumes.sortOrder.max()])
                  ..where(_db.volumes.manuscriptId.equals(manuscriptId)))
                .getSingleOrNull();
        order = (maxOrder?.read(_db.volumes.sortOrder.max()) ?? -1) + 1;
      }
      // CR-11：标题序号按实际落库的 order 推导，与 sortOrder 同源。
      // 此前按「当前卷数+1」推导，删卷后卷数减少而 order 不减 → 重名。
      final resolvedTitle = (trimmed != null && trimmed.isNotEmpty)
          ? trimmed
          : _volumeTitleByOrder(order);
      await _db
          .into(_db.volumes)
          .insert(
            VolumesCompanion.insert(
              id: id,
              manuscriptId: manuscriptId,
              title: Value(resolvedTitle),
              sortOrder: Value(order),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  });

  /// 读取作品全部卷（按 sort_order）
  Future<List<Volume>> listVolumes(String manuscriptId) async {
    return (_db.select(_db.volumes)
          ..where((t) => t.manuscriptId.equals(manuscriptId))
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .get();
  }

  /// 批次95-4：读取单卷（写作页面包屑按 volumeId 取卷名）
  Future<Volume?> getVolume(String volumeId) async {
    return (_db.select(
      _db.volumes,
    )..where((t) => t.id.equals(volumeId))).getSingleOrNull();
  }

  /// 删除卷（批次96-4：事务内先软删卷内全部章节进回收站，再删卷）
  /// 不再散落到「散落」组——卷内章节一并删除（回收站可恢复，语义与单章删除一致）。
  /// 外键 ON DELETE SET NULL 仍作兜底：软删章节的 volume_id 随卷删除被置空，
  /// 恢复后落入「散落」组，符合「卷已删除」的事实。
  Future<void> deleteVolume(String volumeId) =>
      guardRepoWrite('volume', 'deleteVolume', () async {
        await _db.transaction(() async {
          // C78 批次2a（决策5）：标记 stale 前必须复刻下方 update 的
          // status == 'draft' 过滤——卷内已在回收站的 archived 章节不在本次影响
          // 范围内，按「该卷全部章节」取集会多标它们（ADR 漏记了此条件）。
          final stale = FactStaleService(_db);
          final targets =
              await (_db.select(_db.chapters)..where(
                    (t) =>
                        t.volumeId.equals(volumeId) & t.status.equals('draft'),
                  ))
                  .get();
          for (final c in targets) {
            await stale.markChapterStale(
              manuscriptId: c.manuscriptId,
              chapterNo: c.sortOrder,
              chapterHash: chapterFingerprint(c.content),
            );
          }
          await (_db.update(_db.chapters)..where(
                (t) => t.volumeId.equals(volumeId) & t.status.equals('draft'),
              ))
              .write(
                ChaptersCompanion(
                  status: const Value('archived'),
                  updatedAt: Value(nowSec()),
                ),
              );
          await (_db.delete(
            _db.volumes,
          )..where((t) => t.id.equals(volumeId))).go();
        });
      });

  /// 设置章节所属卷（volumeId null = 移出卷 → 未分卷）
  Future<void> setChapterVolume(String chapterId, String? volumeId) =>
      guardRepoWrite('volume', 'setChapterVolume', () async {
        await (_db.update(
          _db.chapters,
        )..where((t) => t.id.equals(chapterId))).write(
          ChaptersCompanion(
            volumeId: Value(volumeId),
            updatedAt: Value(nowSec()),
          ),
        );
      });

  /// 批次96-1：移动章节到目标卷末尾（跨卷归属调整）
  /// 事务内：
  ///   ① 计算目标卷内最大 sort_order + 1 作为新顺序（null = 未分卷组内）
  ///   ② 设置 volumeId + 更新 sort_order
  /// 与 setChapterVolume 的区别：后者保持原 sort_order（章节会按原全局序
  /// 插入目标卷任意位置），本方法保证落到目标卷末位，顺序语义直观。
  Future<void> moveChapterToVolumeEnd(String chapterId, String? volumeId) =>
      guardRepoWrite('volume', 'moveChapterToVolumeEnd', () async {
        await _db.transaction(() async {
          final maxOrder =
              await (_db.selectOnly(_db.chapters)
                    ..addColumns([_db.chapters.sortOrder.max()])
                    ..where(
                      volumeId == null
                          ? _db.chapters.volumeId.isNull()
                          : _db.chapters.volumeId.equals(volumeId),
                    ))
                  .getSingleOrNull();
          final order =
              (maxOrder?.read(_db.chapters.sortOrder.max()) ?? -1) + 1;
          await (_db.update(
            _db.chapters,
          )..where((t) => t.id.equals(chapterId))).write(
            ChaptersCompanion(
              volumeId: Value(volumeId),
              sortOrder: Value(order),
              updatedAt: Value(nowSec()),
            ),
          );
        });
      });

  /// 批次92-2：重命名卷（鱼写作长按驱动模型——长按卷头 → 重命名）
  ///
  /// 空名回退自动命名，与 [createVolume] 同源（CR-13 修复）：二者都走
  /// [_volumeTitleByOrder]，不再各自给一套兜底文案（此前一处给「第一卷」、
  /// 一处给「未命名卷」，用户侧表现为同名空卷两种叫法）。
  Future<void> updateVolumeTitle(String volumeId, String title) =>
      guardRepoWrite('volume', 'updateVolumeTitle', () async {
        final trimmed = title.trim();
        if (trimmed.isNotEmpty) {
          await _writeVolumeTitle(volumeId, trimmed);
          return;
        }
        final current = await getVolume(volumeId);
        if (current == null) return;
        await _writeVolumeTitle(
          volumeId,
          _volumeTitleByOrder(current.sortOrder),
        );
      });

  Future<void> _writeVolumeTitle(String volumeId, String title) async {
    await (_db.update(_db.volumes)..where((t) => t.id.equals(volumeId))).write(
      VolumesCompanion(title: Value(title), updatedAt: Value(nowSec())),
    );
  }

  /// 计算新建卷的自动标题（「第X卷」）。
  ///
  /// CR-11 修复：序号按 **MAX(sort_order)+1** 推导，与 [createVolume] 的
  /// sortOrder 同源。此前按 `volumes.length + 1` 推导——删掉非末卷后
  /// length 减小而 MAX(sort_order) 不变，两个基准独立漂移，新建卷必然与
  /// 现存卷重名（实测：删「第二卷」后新建得到第二个「第三卷」）。
  String nextVolumeTitle(List<Volume> volumes) {
    var maxOrder = -1;
    for (final v in volumes) {
      if (v.sortOrder > maxOrder) maxOrder = v.sortOrder;
    }
    return _volumeTitleByOrder(maxOrder + 1);
  }

  /// 「第X卷」的唯一构造处（sort_order → 标题），供 [nextVolumeTitle]
  /// 与 [updateVolumeTitle] 共用，避免同源实现分歧。
  String _volumeTitleByOrder(int sortOrder) {
    return '第${intToChineseNumber(sortOrder + 1)}卷';
  }
}
