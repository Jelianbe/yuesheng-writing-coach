// ─────────────────────────────────────────────────────────────
// chat_reference_controller — 聊天页引用/上传/保存动作控制器
//
// 从 chat_reference.dart（原 part/extension）真分解而来：
//   handleUploadFile / handleUploadComplete / refreshAfterUpload
//   / handleSkipPractice / handleSaveToFile / handleMention
//   / handleMentionSelect / handleOpenReferences
//   / openPickerFromReferencesSheet / handleReferencesChanged
//   / loadPrimaryRefTitle
//
// 依赖经 [ChatPageHost] 显式注入；消息刷新委托 [ChatSessionController]。
// ─────────────────────────────────────────────────────────────

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/decode_guard.dart';

import '../../config/app_palette.dart';
import '../../config/app_theme.dart';
import '../../data/database/database.dart';
import '../../data/repositories/session_repository.dart';
import '../../providers/app_providers.dart';
import '../../providers/capability_providers.dart';
import '../../providers/chat_attachment_provider.dart';
import '../../providers/chat_store.dart';
import '../../providers/manuscript_providers.dart';
import '../../providers/practice_providers.dart';
import '../../providers/session_providers.dart';
import '../../providers/ui_overlay_provider.dart';
import '../../services/image_attachment.dart';
import '../../services/message_card_service.dart';
import '../../services/work_import_service.dart';
import '../../types/teaching_types.dart';
import '../growth/diagnosis_picker_sheet.dart';
import 'abandon_practice_modal.dart';
import 'chat_page_host.dart';
import 'chat_session_controller.dart';
import '../../widgets/import_success_sheet.dart';
import 'reference_bar.dart';
import 'reference_picker.dart';
import 'save_to_file_sheet.dart';
import 'work_import_sheet.dart';
import '../../widgets/yue_sheet.dart';
import '../../config/svc_copy.dart';

/// 聊天页引用与文件相关动作
class ChatReferenceController {
  final ChatPageHost host;
  final ChatSessionController session;

  ChatReferenceController(this.host, this.session);

  /// C147：选图成功 → bytes+mime 编码成 image_url content block 暂存（provider）。
  /// R-009/R-027：本方法不生成任何「看图总结/评判」指令文本，图片仅作引用材料。
  void attachPickedImage(Uint8List bytes, String name) {
    host.ref
        .read(pendingAttachmentsProvider.notifier)
        .add(buildImageContentBlock(bytes, mimeTypeFromName(name)));
    if (!host.mounted) return;
    host.ref.read(uiOverlayProvider.notifier).showToast('图片已附加，发送消息时随附送给教练');
  }

  /// + 按钮：打开作品导入弹层（对齐 RN chat.tsx onUploadFile → showUploadModal）
  Future<void> handleUploadFile() async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    unawaited(
      showYueModalBottomSheet<void>(
        context: host.context,
        isScrollControlled: true,
        builder: (_) => WorkImportSheet(
          sessionId: bootstrap.sessionId,
          onUploadComplete: handleUploadComplete,
          // C147：图片分叉——选图即挂为待发附件（不导入章节）
          onPickedImage: attachPickedImage,
        ),
      ),
    );
  }

  /// 导入完成：显示成功引导弹层（对齐 RN ImportSuccessSheet），
  /// 并刷新消息/引用（主引用已建，下轮对话注入引用上下文）
  ///
  /// 2026-12-27（舰长盲点轮）：诊断目标不再暗默认第一章 —— 弹层按钮直接写
  /// 「诊断《第一章》」，多章时给「换一章诊断」，让用户看得见、改得动。
  void handleUploadComplete(WorkImportResult result) {
    if (!host.mounted) return;
    showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (_) => ImportSuccessSheet(
        manuscriptTitle: result.title,
        chapterCount: result.chapterCount,
        manuscriptId: result.manuscriptId,
        chapterId: result.firstChapterId,
        chapterTitle: result.firstChapterTitle,
        onPickChapter: result.chapterCount > 1
            ? () => _pickChapterToDiagnose(result)
            : null,
        onClose: refreshAfterUpload,
        onDiagnose: () {
          // 立即诊断：记录待诊断章节 → 自动诊断（对齐 RN startDiagnosis=true&chapterId=X）
          _scheduleDiagnosis(result.firstChapterId);
          refreshAfterUpload();
        },
      ),
    );
  }

  /// 记录待诊断章并刷新（空 id 不动，避免触发一次空诊断）。
  void _scheduleDiagnosis(String chapterId) {
    if (chapterId.isEmpty) return;
    host.ref.read(pendingDiagnosisChapterProvider.notifier).state = chapterId;
  }

  /// 「换一章诊断」：只列刚导入这本书的章节，选完照常走自动诊断。
  void _pickChapterToDiagnose(WorkImportResult result) {
    if (!host.mounted) return;
    showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (_) => DiagnosisPickerSheet(
        onlyManuscriptId: result.manuscriptId,
        onSelect: (_, chapter) {
          _scheduleDiagnosis(chapter.id);
          refreshAfterUpload();
        },
      ),
    );
  }

  /// 导入后刷新：重载消息 + 书架作品列表/章节统计即时更新。
  /// 不递增 bookshelfRefreshSignalProvider：信号会触发 BookshelfPage listener
  /// 二次 load，造成重复 DB 全量查询；此处直接走与 BookshelfPage.refreshBookshelf
  /// 等价的统一刷新入口（store 重载一次 + 统计 provider 失效重算）。
  void refreshAfterUpload() {
    if (!host.mounted) return;
    session.reloadMessages();
    host.ref.invalidate(allManuscriptStatsProvider);
    host.ref.read(manuscriptStoreProvider.notifier).loadManuscripts();
  }

  /// 跳过练习：阻断式确认弹窗（对齐 RN AbandonPracticeModal + chat.tsx L486）
  /// 确认跳过 → 清空练习状态（resetPracticeState）→ 子阶段回 DIAGNOSIS
  Future<void> handleSkipPractice() async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    await AbandonPracticeDialog.show(
      host.context,
      onContinue: () {
        // 继续练习：仅关闭弹窗，任务保留（对齐 RN cancelAbandonPractice）
      },
      onConfirmSkip: () async {
        // 确认跳过：清空练习状态 + 子阶段回 DIAGNOSIS（对齐 RN L486）
        host.ref.read(practiceStoreProvider.notifier).resetPractice();
        try {
          await host.ref
              .read(chatServiceProvider)
              .setSubphase(bootstrap.sessionId, TeachingSubphase.diagnosis);
        } catch (_) {
          // 持久化失败保持内存状态（对齐 RN 不阻塞跳过流程）
        }
      },
    );
  }

  /// 「保存到文件」：读取主引用 → 打开 SaveToFileSheet（对齐 RN onSaveToFile）
  ///
  /// 批次 39（引用死数据修复）：无主引用时回退到第一条引用（章节/作品），
  /// 避免 @ 引用场景下保存到文件永远提示「请先关联一本书籍」（死数据）。
  Future<void> handleSaveToFile(Message message) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    final refRepo = host.ref.read(referenceCapabilityProvider);
    final refs = await refRepo.listReferences(bootstrap.sessionId);
    // 主引用优先；无主引用（@ 附加引用场景）回退到第一条章节/作品引用
    final primary =
        refs.where((r) => r.isPrimary == 1).firstOrNull ??
        refs.where((r) => r.refType != 'file').firstOrNull;
    if (primary == null) {
      if (host.mounted) {
        // 真机反馈：底部 SnackBar 完全遮挡输入框，改用全局 toast
        host.ref.read(uiOverlayProvider.notifier).showToast('请先关联一本书籍');
      }
      return;
    }
    if (!host.context.mounted) return;
    // bookId：chapter 主引用用其所属作品，manuscript 主引用用自身
    final bookId = primary.manuscriptId ?? primary.refId;
    await showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (_) => SaveToFileSheet(
        content: message.content,
        bookId: bookId,
        bookTitle: primary.title,
      ),
    );
  }

  /// @ 按钮：打开引用选择器（mention 模式，对齐 RN onMention）
  void handleMention() {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (_) => ReferencePicker(
        mode: 'mention',
        onSelectMention: handleMentionSelect,
      ),
    );
  }

  /// mention 选择：通过 ChatInputState.insertMention 把 @路径 插到光标位置
  void handleMentionSelect(String mentionPath, String title) {
    if (!host.mounted) return;
    host.chatInputKey.currentState?.insertMention(mentionPath);
  }

  /// 引用管理：底部弹层内嵌 ReferenceBar（撤销/设主/批量删除/添加）。
  void handleOpenReferences() {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.only(
              top: AppSpacing.sm,
              bottom: AppSpacing.lg,
            ),
            child: ReferenceBar(
              sessionId: bootstrap.sessionId,
              onPressPicker: () =>
                  openPickerFromReferencesSheet(bootstrap.sessionId, sheetCtx),
              onReferencesChanged: handleReferencesChanged,
              headerAction: IconButton(
                key: const Key('reference-sheet-close'),
                tooltip: '关闭引用管理',
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    Navigator.of(sheetCtx, rootNavigator: true).pop(),
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: host.context.palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// ReferenceBar「+ 添加引用」：关闭管理弹层 → 引用选择器 → 添加引用
  void openPickerFromReferencesSheet(String sessionId, BuildContext sheetCtx) {
    if (!host.mounted) return;
    // 管理弹层挂在 root Navigator（useRootNavigator=true）；必须在 root 上 pop，
    // 误拿 host.context（分支 Navigator）会 pop 掉聊天页分支路由 → 黑屏/空栈。
    Navigator.of(sheetCtx, rootNavigator: true).pop();
    final refRepo = host.ref.read(referenceCapabilityProvider);
    showYueModalBottomSheet<void>(
      context: host.context,
      isScrollControlled: true,
      builder: (sheetCtx) => ReferencePicker(
        mode: 'default',
        onSelect: (refType, refId, title) async {
          try {
            // 从管理入口添加的引用保持附加身份（主引用可在弹层内切换）
            await refRepo.addReference(sessionId, refType, refId);
            unawaited(handleReferencesChanged('add', refType, title));
            if (host.context.mounted) {
              ScaffoldMessenger.of(
                host.context,
              ).showSnackBar(SnackBar(content: Text('已添加引用：$title')));
            }
          } catch (_) {
            if (host.context.mounted) {
              ScaffoldMessenger.of(
                host.context,
              ).showSnackBar(SnackBar(content: Text(kOperationFailed('添加引用'))));
            }
          }
        },
      ),
    );
  }

  /// 引用变更（设主/移除/添加）→ 插入 reference_change 卡片 + 刷新消息列表。
  Future<void> handleReferencesChanged(
    String action,
    String refType,
    String refTitle,
  ) async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null) return;
    try {
      await insertReferenceChangeCard(
        SessionRepository(host.ref.read(appDatabaseProvider)),
        bootstrap.sessionId,
        ReferenceChangeCardPayload(
          action: action,
          refType: refType,
          refTitle: refTitle,
        ),
      );
      final messages = await SessionRepository(
        host.ref.read(appDatabaseProvider),
      ).listMessages(bootstrap.sessionId);
      host.ref.read(chatStoreProvider.notifier).setMessages(messages);
    } catch (e, st) {
      // 卡片写入失败不阻断主操作（引用变更本身已生效）——交互批 #4：补留痕
      logSilentDegrade(
        operation: 'appendReferenceChangeCard',
        error: e,
        stack: st,
      );
    }
    // 设主/添加/移除后主引用可能变了，刷新头部小字
    unawaited(loadPrimaryRefTitle());
  }

  /// 加载当前会话主引用书名（头部小字展示）。
  /// 主引用 = references 里 isPrimary==1；无主引用时回退第一条章节/作品引用
  /// （与 handleSaveToFile 口径一致），都没有则 null -> 显示「未关联书籍」。
  Future<void> loadPrimaryRefTitle() async {
    final bootstrap = host.ref.read(sessionBootstrapProvider).valueOrNull;
    if (bootstrap == null || !host.mounted) return;
    try {
      final refs = await host.ref
          .read(referenceCapabilityProvider)
          .listReferences(bootstrap.sessionId);
      final primary =
          refs.where((r) => r.isPrimary == 1).firstOrNull ??
          refs.where((r) => r.refType != 'file').firstOrNull;
      if (!host.mounted) return;
      host.setPrimaryRefTitle(primary?.title);
    } catch (_) {
      // 读取失败保持现状（头部小字降级为未关联文案）
    }
  }
}
