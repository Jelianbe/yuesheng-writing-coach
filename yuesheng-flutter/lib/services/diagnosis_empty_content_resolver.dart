// ─────────────────────────────────────────────────────────────
// diagnosis_empty_content_resolver — 空响应判真与回执裁决（从 DiagnosisFlowHandler 真分解）
//
// 依赖以显式回调注入（不 import 宿主、防循环依赖）：
//   - hasOutlineService / readOutlineEntityCount：大纲实体数探测；
// 行为与宿主原私有方法逐字等价，仅去掉未使用的 sessionId 形参。
// ─────────────────────────────────────────────────────────────

import 'package:writingcoach/config/svc_copy.dart'
    show kEmptyContentSavedNotice;
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/services/reply_receipt_guard.dart'
    show ReceiptAction, ReceiptStatus, ReplyReceiptGuard;
import 'package:writingcoach/services/sse_bad_frame_trace.dart'
    show shouldAbortEmptyContent;
import 'package:writingcoach/types/teaching_types.dart' show ParsedDiagnosis;

/// S4b（R6，Q1 甲）：空正文判真（treatAsValid）时的升级占位文案，替换病根文案
/// 「诊断完成。」——后者把「正常零点评」与「输出故障」压成一个笼统说法。
///
/// 按保存物分型（diagnosis 优先于大纲实体）：有诊断块 → `诊断数据已保存（N 条症候）`；
/// 仅有大纲实体 → `大纲实体已保存（N 条）`；两者都必带「缺文字点评 / 临时故障」。
/// 硬约束（PRD §6.2）：①两件事齐说；②无「失败/错误」全盘否定措辞；③教学语气。
String emptyContentPlaceholder({int? syndromeCount, int? entityCount}) =>
    kEmptyContentSavedNotice(
      syndromeCount: syndromeCount,
      entityCount: entityCount,
    );

/// 空响应判真判定：combinedContent 为空时按既有判据判定 treatAsValid，
/// 并带回保存物计数（诊断块 → 症候数；仅大纲实体 → 实体数）；非空正文直接返回 isEmptyContent=false。
Future<
  ({
    bool isEmptyContent,
    bool treatAsValid,
    int? syndromeCount,
    int? entityCount,
  })
>
resolveEmptyContentValidity({
  required String combinedContent,
  required ParsedDiagnosis? diagnosis,
  required ReferenceItem? primaryRef,
  required bool Function() hasOutlineService,
  required Future<int> Function(String chapterId) readOutlineEntityCount,
}) async {
  final isEmptyContent = combinedContent.trim().isEmpty;
  if (!isEmptyContent) {
    return (
      isEmptyContent: false,
      treatAsValid: false,
      syndromeCount: null,
      entityCount: null,
    );
  }
  if (diagnosis != null) {
    return (
      isEmptyContent: true,
      treatAsValid: true,
      syndromeCount: diagnosis.syndromes.length,
      entityCount: null,
    );
  }
  if (hasOutlineService() && primaryRef?.refType == 'chapter') {
    final c = await readOutlineEntityCount(primaryRef!.refId);
    if (c > 0) {
      return (
        isEmptyContent: true,
        treatAsValid: true,
        syndromeCount: null,
        entityCount: c,
      );
    }
  }
  return (
    isEmptyContent: true,
    treatAsValid: false,
    syndromeCount: null,
    entityCount: null,
  );
}

/// 空响应判真故障 + 回执（parseAndPersist 后段）。
Future<
  ({
    bool aborted,
    String finalContent,
    String assistantContent,
    String receiptNote,
  })
>
resolveFinalAssistantContent({
  required String combinedContent,
  required ParsedDiagnosis? diagnosis,
  required ReferenceItem? primaryRef,
  required bool hadBadFrames,
  required bool Function() hasOutlineService,
  required Future<int> Function(String chapterId) readOutlineEntityCount,
}) async {
  // S4b：判真同时记下保存物计数，供占位文案分型（诊断块优先于大纲实体）
  final validity = await resolveEmptyContentValidity(
    combinedContent: combinedContent,
    diagnosis: diagnosis,
    primaryRef: primaryRef,
    hasOutlineService: hasOutlineService,
    readOutlineEntityCount: readOutlineEntityCount,
  );
  if (validity.isEmptyContent &&
      shouldAbortEmptyContent(validity.treatAsValid, hadBadFrames)) {
    return (
      aborted: true,
      finalContent: '',
      assistantContent: '',
      receiptNote: '',
    );
  }
  final finalContent = validity.isEmptyContent
      ? emptyContentPlaceholder(
          syndromeCount: validity.syndromeCount,
          entityCount: validity.entityCount,
        )
      : combinedContent;
  // S4b：占位文案显式含「已保存」声明（诊断落库或大纲实体已持久化均属事实），防 ReplyReceiptGuard 误降级。
  final performedActions = <ReceiptAction>{
    if (diagnosis != null || validity.entityCount != null) ReceiptAction.saved,
  };
  final receiptResult = ReplyReceiptGuard.sanitize(
    finalContent,
    receipts: performedActions,
  );
  final note = receiptResult.status == ReceiptStatus.humanReviewPending
      ? ' | 回执降级: ${receiptResult.downgraded.map((a) => a.claimPhrase).join('、')}'
      : '';
  return (
    aborted: false,
    finalContent: finalContent,
    assistantContent: receiptResult.text,
    receiptNote: note,
  );
}
