// ─────────────────────────────────────────────────────────────
// DiagnosisOutlineMaterialReader — 摘要卡观察读侧的设定/大纲材料读取
//
// 2026-12-12 G8 接线：从 DiagnosisFlowHandler 纯位移抽出，职责单一——
// 会话主引用章节 → 所属手稿 → 大纲服务拼装实体 + active 印象原文。
// 行为逐字保持：拼装顺序、active 过滤、别名括号、「；」连接、空 ⇒ null。
// ─────────────────────────────────────────────────────────────

// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/services/outline_service.dart';

/// 读取摘要卡观察读侧用的设定/大纲材料。
///
/// 取值失败（仓储未装配 / 主引用非章节 / 章节读不到 / 查询异常）一律返回
/// `null`：`null` / 空白 = 该来源**未测**，不是「0 命中」，不兜底拼空串。
class DiagnosisOutlineMaterialReader {
  final ReferenceCapability _referenceRepo;
  final ChapterRepository _chapterRepo;
  final OutlineRepository? _outlineRepo;

  /// 降级留痕回调（与 handler 的 SafeRun 同形）；未注入则仅静默返回 null。
  final void Function(String stage, Object error, StackTrace stack)? _onSafeRun;

  DiagnosisOutlineMaterialReader({
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    OutlineRepository? outlineRepo,
    void Function(String stage, Object error, StackTrace stack)? onSafeRun,
  }) : _referenceRepo = referenceRepo,
       _chapterRepo = chapterRepo,
       _outlineRepo = outlineRepo,
       _onSafeRun = onSafeRun;

  /// 取该会话主引用章节所属手稿的大纲材料；无材料 / 取值失败 ⇒ null。
  Future<String?> read(String sessionId) async {
    final outlineRepo = _outlineRepo;
    if (outlineRepo == null) return null;
    try {
      final ref = await _resolvePrimaryRef(sessionId);
      final chapterId = ref.refType == 'chapter' ? ref.refId : null;
      if (chapterId == null || chapterId.isEmpty) return null;
      final chapter = await _chapterRepo.getChapter(chapterId);
      if (chapter == null) return null;
      final outlineService = OutlineService(outlineRepo);
      return await outlineService.buildOutlineMaterialText(
        chapter.manuscriptId,
      );
    } catch (e, s) {
      _onSafeRun?.call('大纲材料读取失败（摘要卡观察读侧）', e, s);
      return null;
    }
  }

  /// 解析会话主引用（refType / refId）；失败 ⇒ 双 null。
  Future<({String? refType, String? refId})> _resolvePrimaryRef(
    String sessionId,
  ) async {
    try {
      final refs = await _referenceRepo.listReferences(sessionId);
      if (refs.isNotEmpty) {
        final primary = refs.firstWhere(
          (r) => r.isPrimary == 1,
          orElse: () => refs.first,
        );
        return (refType: primary.refType, refId: primary.refId);
      }
    } catch (e, s) {
      _onSafeRun?.call('引用查询失败', e, s);
    }
    return (refType: null, refId: null);
  }
}
