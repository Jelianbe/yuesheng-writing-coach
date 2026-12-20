// ─────────────────────────────────────────────────────────────
// recap_providers — 摘要层的**只读**读数面（写作页专用）
//
// 只做一件事：把「上一章摘要」读出来给 UI。**没有写入口**，也不暴露生成服务：
// 写路径唯一在 `writing_coach_panel_diagnosis_runner.dart`（诊断成功后触发）。
//
// ★ 摘要不进诊断 prompt：本文件的消费者只有写作页 UI（`chapter_recap_strip.dart`）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repositories/app_state_repository.dart';
import '../data/repositories/chapter_repository.dart';
import '../services/chapter_recap_wiring.dart';
import 'app_providers.dart';

/// 章节 id → 上一章摘要（无前章/无摘要/读出异常 ⇒ null，UI 不显示）。
///
/// ★ **autoDispose 是判据不是优化**：`family` 不带 autoDispose 时，同一章的结果会被
///   永久缓存 ⇒ 改完上一章正文、回到本章重开面板，摘要条仍显示绿态（stale 不刷新）。
///   实测：`T-20261220-03` 真机验证第一轮就是被缓存挡住，灰态没出来。
///   关面板即释放 ⇒ 每次打开按当前正文 hash 重算 stale。
final previousChapterRecapProvider = FutureProvider.autoDispose
    .family<ChapterRecapView?, String>((ref, chapterId) async {
      final db = ref.watch(appDatabaseProvider);
      final wiring = ChapterRecapWiring(
        appState: AppStateRepository(db),
        chapterRepo: ChapterRepository(db),
      );
      try {
        return await wiring.readPreviousChapterRecap(chapterId);
      } catch (_) {
        // 读侧失败不许影响写作页：当没有摘要处理
        return null;
      }
    });
