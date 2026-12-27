// ─────────────────────────────────────────────────────────────
// message_injector_fact — 事实表驱动观察支（C1-5 第 2 批下沉）
//
// 从 message_injector.dart 逐字位移：声线漂移 / 时序矛盾 / 世界观设定 /
// 因果链断裂 / 情节闭环五类事实表观察段。世界事实闸门见
// message_injector_world.dart；设定命中展开见 message_injector_setting.dart。
// 本批只改文件边界：不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/chapter_number.dart' show buildChapterNoMap;
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/event_fact_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show
        ReferenceItem,
        buildConflictObservationsContext,
        buildCausalityBreakContext,
        buildSpeechLayerContext,
        buildSubplotClosureContext,
        findKeywordExcerpt;
import 'package:writingcoach/services/character_identity.dart';
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/event_causality_detector.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/message_injector_setting.dart';
import 'package:writingcoach/services/message_injector_world.dart';
import 'package:writingcoach/utils/style_fingerprint.dart';
import 'package:writingcoach/services/subplot_closure_detector.dart';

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

/// 事实表观察持有者：接收编排器注入的仓储，承载事实表驱动观察段注入。
/// MessageInjector 公开方法经章节观察编排器委托到本类，不另起转发壳。
class FactObservationSupport {
  final ChapterRepository _chapterRepo;
  final StudentModelRepository _studentModelRepo;
  final CharacterFactRepository? _characterFactRepo;
  final EventFactRepository? _eventFactRepo;
  final SubplotFactRepository? _subplotFactRepo;
  final DiagnosisCommitter _diagnosisCommitter;
  final WorldFactInjectionSupport _world;

  FactObservationSupport({
    required ChapterRepository chapterRepo,
    required StudentModelRepository studentModelRepo,
    required CharacterFactRepository? characterFactRepo,
    required EventFactRepository? eventFactRepo,
    required SubplotFactRepository? subplotFactRepo,
    required DiagnosisCommitter diagnosisCommitter,
    required WorldFactRepository? worldFactRepo,
  }) : _chapterRepo = chapterRepo,
       _studentModelRepo = studentModelRepo,
       _characterFactRepo = characterFactRepo,
       _eventFactRepo = eventFactRepo,
       _subplotFactRepo = subplotFactRepo,
       _diagnosisCommitter = diagnosisCommitter,
       _world = WorldFactInjectionSupport(
         chapterRepo: chapterRepo,
         worldFactRepo: worldFactRepo,
       );

  /// 事实表核心观察：声线漂移 / 冲突 / 世界观设定 / 因果 / 支线收束。
  ///
  /// 五者参数口径一致、顺序串行注入（R-019 从编排 helper 拆出）。
  Future<void> injectFactObservations({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _injectVoiceDriftObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectConflictObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _world.injectWorldSettingObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectCausalityObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _injectSubplotClosureObservation(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// §5.1.2：声线漂移检测 + 提示注入（L3 style_fingerprint → L1 实时提示）
  Future<void> _injectVoiceDriftObservation({
    required String sessionId,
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
      final current = extractStyleFingerprint(chapter.content);
      if (current == null) return;
      final baseline = await _studentModelRepo.getStyleFingerprint(sessionId);
      final hints = (baseline == null || baseline.sentencesCount == 0)
          ? const <String>[]
          : detectVoiceDrift(baseline, current);
      if (hints.isEmpty) {
        await _studentModelRepo.updateStyleFingerprint(sessionId, current);
      } else {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(
          ChatMessage(
            role: 'system',
            content: _diagnosisCommitter.buildDriftHintContext(hints),
          ),
        );
      }
    } catch (e, st) {
      _logSafeRun('漂移检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.3：时序矛盾冲突观察（A6 首步）
  Future<void> _injectConflictObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_characterFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final facts = await _characterFactRepo.listCharacters(
        chapter.manuscriptId,
      );
      if (facts.isEmpty) return;
      // C78 批次2b（§5.3）：改走共享判据入口——先按身份合并（别名行不漏检），
      // 再检测；摘录仍在本地填（AI 侧用当前诊断章节正文，与判据刻意分离）。
      // 逐行等价于原 .map() 构造 inputs + detectCharacterConflicts + 填 excerpt，
      // 零行为变更，唯一差别是**先做了身份合并**（原逻辑漏掉的一环）。
      // 2026-12-27：章号改走「现列表序位」（ADR-C95/C96）——此前用 `chapter`
      // 那列（AI 标称号 / 用户手填数 / 旧机器链路 sort_order 混写）印「第N章」，
      // 删过首章的稿会把章号说错。读列表失败就不给表，退回旧口径（不阻断注入）。
      final chapterNoMap = await _chapterNoMapOf(chapter.manuscriptId);
      final raw = detectConflictsForFacts(facts, chapterNoMap: chapterNoMap);
      final observations = fillConflictExcerpts(raw, chapter.content);
      final ctx = buildConflictObservationsContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
      // 话语层提示（T-20261219-18 / ADR-0025）：与 F05 同阶段、同 markStage；
      // 输入复用身份合并后的同一口径（detectSpeechLayerObservationsForFacts），
      // 输出为「非矛盾」提示，不进矛盾段。
      final speechCtx = buildSpeechLayerContext(
        detectSpeechLayerObservationsForFacts(facts),
      );
      if (speechCtx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: speechCtx));
      }
    } catch (e, st) {
      _logSafeRun('冲突检测失败不阻断主流程', e, st);
    }
  }

  /// 稿件章号表（sortOrder → 展示号）；读库失败 / 无章 ⇒ null（调用方退回旧口径）。
  Future<Map<int, int>?> _chapterNoMapOf(String manuscriptId) async {
    try {
      return buildChapterNoMap(await _chapterRepo.listChapters(manuscriptId));
    } catch (e, st) {
      _logSafeRun('章号表读取失败，F05 退回旧章号口径', e, st);
      return null;
    }
  }

  /// §5.1.4：因果链断裂观察
  Future<void> _injectCausalityObservation({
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
      final inputs = events
          .map(
            (e) => (
              name: e.name,
              chapter: e.chapter,
              eventType: e.eventType,
              causeEventId: e.causeEventId,
              effectEventId: e.effectEventId,
              // C78 批次2b（§5.3）：EventFact.stale 是 **int**（SQLite 布尔惯例，
              // drift 生成为 `final int stale`），typedef 定的是 bool，故显式转换。
              stale: e.stale != 0,
            ),
          )
          .toList();
      final raw = detectCausalityBreaks(inputs);
      final observations = raw
          .map(
            (o) => CausalityBreakObservation(
              name: o.name,
              chapter: o.chapter,
              eventType: o.eventType,
              description: o.description,
              excerpt: findKeywordExcerpt(chapter.content, o.name),
            ),
          )
          .toList();
      final ctx = buildCausalityBreakContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('因果链检测失败不阻断主流程', e, st);
    }
  }

  /// §5.1.5：情节闭环观察
  Future<void> _injectSubplotClosureObservation({
    required String sessionId,
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(_kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    if (_subplotFactRepo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final subplots = await _subplotFactRepo.listSubplots(
        chapter.manuscriptId,
      );
      if (subplots.isEmpty) return;
      // A8：现存章节 sortOrder 集合 —— 引入章已被删的「幽灵支线」先剔除，
      // 否则其 introducedKey 指向不存在的章，被误算成「引入后 N 章未回收」。
      final existingChapters = await _chapterRepo.listChapters(
        chapter.manuscriptId,
      );
      final existingSortOrders = existingChapters
          .map((c) => c.sortOrder)
          .toSet();
      final inputs = dropGhostIntroducedSubplots(
        _subplotInputs(subplots),
        existingSortOrders,
      );
      if (inputs.isEmpty) return;
      final raw = detectUnclosedSubplots(
        inputs,
        currentChapter: chapter.sortOrder,
      );
      final observations = _attachSubplotExcerpts(raw, chapter.content);
      final ctx = buildSubplotClosureContext(observations);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('情节闭环检测失败不阻断主流程', e, st);
    }
  }

  /// 检测器输出补「关键词摘录」→ 最终观察列表（R-019 拆出）。
  List<UnclosedSubplotObservation> _attachSubplotExcerpts(
    List<UnclosedSubplotObservation> raw,
    String chapterContent,
  ) {
    return raw
        .map(
          (o) => UnclosedSubplotObservation(
            name: o.name,
            introducedChapter: o.introducedChapter,
            currentChapter: o.currentChapter,
            description: o.description,
            excerpt: findKeywordExcerpt(chapterContent, o.name),
          ),
        )
        .toList();
  }

  /// 支线行 → F11 检测器输入（`N12-F3b` / `ADR-C96`）。
  ///
  /// ★ 身份与展示值**分开传**：减法判据吃 [SubplotFactInput.introducedSortOrder]
  ///   （= `subplot_fact.introduced_chapter_sort_order`）；存量行该列为 null ⇒
  ///   检测器退回 [SubplotFactInput.introducedChapter]。描述文案仍用 AI 原报的
  ///   那个数 —— phase 1 不改任何可见输出。
  /// 独立成方法（而非内联 `.map`）：它承载了一条**语义**（两个数不同义），
  /// 内联时只能以注释形式飘在列表字面量里。
  List<SubplotFactInput> _subplotInputs(List<SubplotFact> rows) {
    return [
      for (final s in rows)
        (
          name: s.name,
          introducedChapter: s.introducedChapter,
          resolvedChapter: s.resolvedChapter,
          introducedSortOrder: s.introducedChapterSortOrder,
        ),
    ];
  }
}
