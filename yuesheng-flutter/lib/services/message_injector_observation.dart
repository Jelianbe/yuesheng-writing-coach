// ─────────────────────────────────────────────────────────────
// message_injector_observation — 章节观察注入编排支（C1-5 第 2 批下沉）
//
// 从 message_injector.dart 逐字位移：章节诊断观察项注入编排 + 正文驱动
// 观察段（基础文法 / 对话标签 / 故事结构画像）。事实表驱动观察（声线漂移 /
// 时序矛盾 / 世界观设定 / 因果链 / 情节闭环）见 message_injector_fact.dart；
// 世界事实闸门见 message_injector_world.dart；设定命中展开见
// message_injector_setting.dart。本批只改文件边界：不改行为 / 文案 /
// 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/event_fact_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem, buildDialogueTagContext, buildGrammarLexicalContext;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/dialogue_tag_detector.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/grammar_lexical_detector.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/message_injector_fact.dart';
import 'package:writingcoach/services/message_injector_setting.dart';
import 'package:writingcoach/services/story_structure_profile.dart';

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

/// 章节观察编排持有者：接收编排器注入的仓储与协作支，编排各观察段注入。
/// MessageInjector 公开方法直接委托到本类，不另起转发壳。
class ChapterObservationInjectionSupport {
  final ChapterRepository _chapterRepo;
  final DiagnosisRepository _diagnosisRepo;
  final EventFactRepository? _eventFactRepo;
  final FactObservationSupport _fact;
  final SettingInjectionSupport _setting;

  ChapterObservationInjectionSupport({
    required ChapterRepository chapterRepo,
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required CharacterFactRepository? characterFactRepo,
    required EventFactRepository? eventFactRepo,
    required SubplotFactRepository? subplotFactRepo,
    required DiagnosisCommitter diagnosisCommitter,
    required WorldFactRepository? worldFactRepo,
    required SettingInjectionSupport setting,
  }) : _chapterRepo = chapterRepo,
       _diagnosisRepo = diagnosisRepo,
       _eventFactRepo = eventFactRepo,
       _fact = FactObservationSupport(
         chapterRepo: chapterRepo,
         studentModelRepo: studentModelRepo,
         characterFactRepo: characterFactRepo,
         eventFactRepo: eventFactRepo,
         subplotFactRepo: subplotFactRepo,
         diagnosisCommitter: diagnosisCommitter,
         worldFactRepo: worldFactRepo,
       ),
       _setting = setting;

  /// 5.1.2 - 5.1.7：章节诊断观察项注入
  ///
  /// chat_service.dart 原 _injectChapterObservations L1344-L1579 = 236 行，
  /// 按 R-019 拆为 7 个 helper（每个观察项独立可降级注入）。
  /// S1（R2）：新增必需参数 [markStage]——7 个观察段在**确认要注入时**
  /// 标记进预算闸门 [BudgetStageNames.ruleDetectors]（先标记后 add，
  /// ctx 为 null 不标记，防产生指向后续消息的脏索引——架构风险 1 纪律）。
  Future<void> injectChapterObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    // ADR-C106 A7：近轮热度所需的历史 user 文本（生产侧从 loaded.history
    // 下传，已排除本轮 content 防 double-count）。默认 const [] = 仅本轮进热度。
    List<String> priorUserTexts = const [],
  }) async {
    await _injectFactTableObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
      priorUserTexts: priorUserTexts,
    );
    await _injectTextObservations(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// R-019 编排 helper：事实表驱动观察（声线漂移 / F05 / 设定层 / F07 / F11）。
  Future<void> _injectFactTableObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    await _fact.injectFactObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectStoryStructureProfile(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    // R-019 拆分（2026-09-17）：设定类观察独立成方法防超 50 行。
    await _setting.injectSettingObservations(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
      priorUserTexts: priorUserTexts,
    );
  }

  /// ADR-0006：故事结构画像注入（事件序列 → 结构指标压缩块）。
  ///
  /// 与 F07 因果观察同款通道（运行时 system 消息、诊断轮守卫、chapter 引用
  /// 守卫、repo 非空守卫、异常不阻断），差异只在内容源：F07 只报「断裂」
  /// 清单，本块给「整体结构画像」（类型分布/因果覆盖/密度曲线/孤儿计数），
  /// 首行强制覆盖度声明（H-1）——事件是诊断派生的，不标注覆盖度就会
  /// 「局部冒充整体」。
  ///
  /// 覆盖度分子 = 本书 diagnosis_results 中 targetRefType=chapter 的
  /// targetRefId 去重集合（真实已诊断章节，非估计）；分母 = 非归档章节数。
  Future<void> _injectStoryStructureProfile({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_eventFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final events = await _eventFactRepo.listEvents(chapter.manuscriptId);
      if (events.isEmpty) return;
      final chapters = await _chapterRepo.listChapters(chapter.manuscriptId);
      if (chapters.isEmpty) return;
      final diagnosedKeys = await _collectDiagnosedChapterKeys(
        chapter.manuscriptId,
      );
      final profile = buildStoryStructureProfile(
        events: events
            .map(
              (e) => (
                name: e.name,
                chapter: e.chapter,
                chapterSortOrder: e.chapterSortOrder,
                eventType: e.eventType,
                causeEventId: e.causeEventId,
                stale: e.stale != 0,
              ),
            )
            .toList(),
        diagnosedChapterKeys: diagnosedKeys,
        totalChapters: chapters.length,
      );
      // H-2/降级路径：画像不可注入 ⇒ 不注入、不报错、不编造。
      if (!profile.injectable) return;
      markStage(BudgetStageNames.ruleDetectors);
      messages.add(ChatMessage(role: 'system', content: profile.text!));
    } catch (e, st) {
      _logSafeRun('结构画像注入失败不阻断主流程', e, st);
    }
  }

  /// 本书已诊断章节的身份键集合（chapter.sort_order 字符串化）。
  /// 诊断行 targetRefType=chapter 的 targetRefId 即 chapter id。
  Future<Set<String>> _collectDiagnosedChapterKeys(String manuscriptId) async {
    final rows = await _diagnosisRepo.listDiagnosesForManuscript(manuscriptId);
    final chapterIds = rows
        .where((r) => r.targetRefType == 'chapter' && r.targetRefId != null)
        .map((r) => r.targetRefId!)
        .toSet();
    if (chapterIds.isEmpty) return const {};
    final chapters = await _chapterRepo.getChaptersByIds(chapterIds.toList());
    return chapters.map((c) => c.sortOrder.toString()).toSet();
  }

  /// R-019 编排 helper：本章正文驱动观察（基础文法 / 对话标签）。
  Future<void> _injectTextObservations({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _injectGrammarObservation(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectDialogueTagObservation(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// §5.1.6：基础文法观察
  Future<void> _injectGrammarObservation({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final issues = detectGrammarLexicalIssues(chapter.content);
      final ctx = buildGrammarLexicalContext(
        issues,
        chapterText: chapter.content,
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('基础文法检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.7：对话标签观察
  Future<void> _injectDialogueTagObservation({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final issues = detectDialogueTagIssues(chapter.content);
      final ctx = buildDialogueTagContext(issues, chapterText: chapter.content);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('对话标签检测失败不阻断主流程', e, st);
    }
  }
}
