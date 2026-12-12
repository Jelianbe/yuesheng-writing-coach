// ─────────────────────────────────────────────────────────────
// message_injector_world — 世界事实注入支（C1-5 第 2 批下沉）
//
// 从 message_injector.dart 逐字位移：世界事实注入闸门（诊断轮守卫 / chapter
// 引用守卫 / world_fact 仓储守卫 / 空稿早退放行拦下）与世界观冲突检测
// （detectConflictsForWorlds）。本批只改文件边界：不改行为 / 文案 / 判据 /
// 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/message_injector_setting.dart';
import 'package:writingcoach/services/world_setting.dart';

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// 诊断请求标记（章节诊断 prompt 的特征子串，
/// 声线漂移 / 冲突观察等统一命中条件）
const String _kDiagnosisRequestMarker = kDiagnosisRequestMarker;

/// 世界事实持有者：接收编排器注入的仓储，承载世界观设定层观察段。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class WorldFactInjectionSupport {
  final ChapterRepository _chapterRepo;
  final WorldFactRepository? _worldFactRepo;

  WorldFactInjectionSupport({
    required ChapterRepository chapterRepo,
    required WorldFactRepository? worldFactRepo,
  }) : _chapterRepo = chapterRepo,
       _worldFactRepo = worldFactRepo;

  /// §5.1.3b：设定层不一致观察（批次 E1-b-2，ADR-C93）
  ///
  /// 与 §5.1.3 的 F05 时序矛盾**并列而独立**：世界观是**规则**、天然带例外
  /// （「灵气稀薄」+「此地有灵脉」是层次不是矛盾），套 F05 判据必产幽灵矛盾
  /// （ADR-C93 D1）。故走独立判据 [detectConflictsForWorlds]。
  ///
  /// 去向**只有 AI 上下文**（ADR-C93 Q4）：不挂 P 编号、不产症候、不进诊断
  /// 面板——判据未经实测，先让 AI 复核兜底，可见化等误报率数据。
  ///
  /// **通路现状**（C3 订正：旧注释「world_fact 当前无生产写入方、恒在
  /// `worlds.isEmpty` 早退」已过时）：world_fact 现已有生产写入方 ——
  /// `WorldEditorService.upsertWorld`、详情页「＋追加设定」、设定正文提炼。
  /// 故本方法**有数据时会真出观察项**，不再恒空；空稿仍在 `worlds.isEmpty` 早退。
  Future<void> injectWorldSettingObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_worldFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final worlds = await _worldFactRepo.listWorlds(chapter.manuscriptId);
      if (worlds.isEmpty) return;
      // 分级供给 L1（世界观侧，2026-09-17）：命中主题展开 + 命中矛盾 +
      // 冷元信息，替代原「每轮全量检测」——成本随对话复杂度而非库容增长
      // （母备忘 §2.3 成本模型）。
      // ADR-C106 A7：本轮用户消息即入参 content。注入发生在历史追加之前
      //（chat_service._finalizeSendContext），此刻 messages 里没有任何 user
      // 消息，故 _lastUserText(messages) 恒空——L1 用户点名匹配因此静默失效。
      final userText = content;
      final hits = matchHitWorlds(
        chapterContent: chapter.content,
        userText: userText,
        worlds: worlds,
      );
      final hitWorlds = [
        for (final w in worlds)
          if (hits.contains(w.name)) w,
      ];
      final ctx = buildWorldHitContext(
        hitNames: hits,
        worlds: worlds,
        conflicts: detectConflictsForWorlds(
          hitWorlds,
          // 2026-12-11：断言 evidence 必须逐字落在本章正文里才参与检测
          // （共享判据 `evidenceInChapter`）。跨章断言的摘录在本章正文里
          // 核不上 ⇒ 不参与 —— 这正是「引文作者对、章标错」那类错位的出口。
          chapterText: chapter.content,
        ),
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('设定层检测失败不阻断主流程', e, st);
    }
  }
}
