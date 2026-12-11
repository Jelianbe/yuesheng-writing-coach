// ─────────────────────────────────────────────────────────────
// message_injector_setting — 设定与事实供给支（C1-5 第 1 批下沉）
//
// 从 message_injector.dart 逐字位移：大纲实体记忆/实体索引、时序事实协议、
// 拒绝记忆聚合、附属文件，以及章节观察中的设定命中展开（人物名片 / 钉选 /
// 热度 / 自定义设定 / 负断言）。本批只改文件边界：不改行为 / 文案 / 判据 /
// 钉值 / 注入顺序。
//
// 世界事实注入闸门（WorldFactGate 放行/拦下）与消息装配尾部意图/引用锚定
// 留后续批，本文件不承载。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/contracts/material_capability.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/event_fact_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/setting_entry_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem, buildParticipatingSettingsContext;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/outline_service.dart';

/// 诊断请求标记（章节诊断 prompt 的特征子串，
/// 声线漂移 / 冲突观察等统一命中条件）。
const String kDiagnosisRequestMarker = '写作诊断分析';

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// 设定与事实供给持有者：接收编排器注入的仓储，承载大纲实体/事实协议/
/// 附属文件与设定命中展开各段。MessageInjector 公开方法直接委托到本类，
/// 不另起转发壳。
class SettingInjectionSupport {
  final ChapterRepository _chapterRepo;
  final CharacterFactRepository? _characterFactRepo;
  final EventFactRepository? _eventFactRepo;
  final SubplotFactRepository? _subplotFactRepo;
  final OutlineRepository? _outlineRepo;
  final SettingEntryRepository? _settingEntryRepo;
  final ReferenceCapability _referenceRepo;
  final MaterialCapability _material;
  final DiagnosisCommitter _diagnosisCommitter;

  /// 懒加载大纲服务缓存
  ///（与 ChatService._ensureOutlineService / DiagnosisCommitter._ensureOutlineService 同语义）
  OutlineService? _outlineService;

  SettingInjectionSupport({
    required ChapterRepository chapterRepo,
    required CharacterFactRepository? characterFactRepo,
    required EventFactRepository? eventFactRepo,
    required SubplotFactRepository? subplotFactRepo,
    required OutlineRepository? outlineRepo,
    required SettingEntryRepository? settingEntryRepo,
    required ReferenceCapability referenceRepo,
    required MaterialCapability material,
    required DiagnosisCommitter diagnosisCommitter,
  }) : _chapterRepo = chapterRepo,
       _characterFactRepo = characterFactRepo,
       _eventFactRepo = eventFactRepo,
       _subplotFactRepo = subplotFactRepo,
       _outlineRepo = outlineRepo,
       _settingEntryRepo = settingEntryRepo,
       _referenceRepo = referenceRepo,
       _material = material,
       _diagnosisCommitter = diagnosisCommitter;

  /// 懒加载大纲服务（批次7 O2 模式）
  OutlineService? _ensureOutlineService() {
    _outlineService ??= _outlineRepo != null
        ? OutlineService(_outlineRepo)
        : null;
    return _outlineService;
  }

  /// 5.1.8：大纲实体协议头注入（无条件——AI 从首轮即知晓 [YS_ENTITY] 协议）。
  /// 返回是否走 §5.1.8 条件命中，后续 injectEntityIndex 据此判定。
  Future<bool> injectEntityMemory({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    if (!content.contains(kDiagnosisRequestMarker)) return false;
    if (primaryRef?.refType != 'chapter') return false;
    final outlineService = _ensureOutlineService();
    if (outlineService == null) return false;
    try {
      messages.add(
        ChatMessage(
          role: 'system',
          content: outlineService.buildEntityProtocolContext(),
        ),
      );
      return true;
    } catch (e, st) {
      _logSafeRun('大纲记忆注入失败不阻断主流程', e, st);
      return false;
    }
  }

  /// 5.1.8（接续）：实体索引上下文注入（有实体才注入）
  Future<void> injectEntityIndex({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    final outlineService = _ensureOutlineService();
    if (outlineService == null) return;
    final chapterId = primaryRef?.refId;
    if (chapterId == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(chapterId);
      if (chapter == null) return;
      final ctx = await outlineService.buildEntityIndexContext(
        chapter.manuscriptId,
      );
      if (ctx != null) {
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('大纲实体索引注入失败不阻断主流程', e, st);
    }
  }

  /// 5.1.9：时序知识图谱事实提取协议注入
  ///
  /// 2026-09-16 设定资料库第一批：注入「拒绝记忆」清单（源头抑制——
  /// AI 不得再次提议学员已否决的 (实体,属性,值)）。
  Future<void> injectFactProtocol({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
  }) async {
    if (primaryRef?.refType != 'chapter') return;
    if (_characterFactRepo == null &&
        _eventFactRepo == null &&
        _subplotFactRepo == null) {
      return;
    }
    final rejected = await collectRejectedFacts(primaryRef);
    messages.add(
      ChatMessage(
        role: 'system',
        content: _diagnosisCommitter.buildFactProtocolContext(rejected),
      ),
    );
  }

  /// 设定资料库第一批：聚合当前作品全部 rejected 断言为拒绝记忆清单。
  /// 从 character 表遍历（world 侧 AI 写入通道未接线，暂无 rejected 来源）。
  Future<List<RejectedFact>> collectRejectedFacts(
    ReferenceItem? primaryRef,
  ) async {
    if (primaryRef?.refType != 'chapter') return const [];
    final repo = _characterFactRepo;
    if (repo == null) return const [];
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return const [];
      final out = <RejectedFact>[];
      for (final c in await repo.listCharacters(chapter.manuscriptId)) {
        for (final a in CharacterFactRepository.parseAssertions(c.assertions)) {
          if (a.status == 'rejected' &&
              a.attribute.isNotEmpty &&
              a.value.isNotEmpty) {
            out.add(
              RejectedFact(
                entity: c.name,
                attribute: a.attribute,
                value: a.value,
              ),
            );
          }
        }
      }
      return out;
    } catch (e, st) {
      _logSafeRun('拒绝记忆聚合失败不阻断主流程', e, st);
      return const [];
    }
  }

  /// 5.2：附属文件上下文注入（V3：AI 可读取书籍下所有文件）
  Future<void> injectAttachedFiles({
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    try {
      final manuscriptId = await deriveManuscriptId(primaryRef);
      if (manuscriptId == null) return;
      final files = await _referenceRepo.listAttachedFiles(manuscriptId);
      if (files.isEmpty) return;
      final fileInfos = files
          .map(
            (f) => AttachedFileInfo(
              fileName: f.fileName,
              fileRole: f.fileRole,
              content: f.content,
            ),
          )
          .toList();
      final fileContext = _material.formatAttachedFiles(fileInfos);
      if (fileContext != null && fileContext.isNotEmpty) {
        markStage(BudgetStageNames.attachedFiles);
        messages.add(ChatMessage(role: 'system', content: fileContext));
      }
    } catch (e, st) {
      _logSafeRun('附属文件注入失败不阻断主流程', e, st);
    }
  }

  /// 5.2 helper：从 primaryRef 推 manuscriptId
  Future<String?> deriveManuscriptId(ReferenceItem? primaryRef) async {
    if (primaryRef == null) return null;
    if (primaryRef.refType == 'manuscript') return primaryRef.refId;
    if (primaryRef.refType == 'chapter') {
      final chapter = await _chapterRepo.getChapter(primaryRef.refId);
      return chapter?.manuscriptId;
    }
    return null;
  }

  /// 设定类观察注入（第二批）：命中展开 →（无命中退化）钉选名片 +
  /// 自定义设定 + 负断言。
  Future<void> injectSettingObservations({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    final hit = await injectHitSettings(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    if (!hit) {
      // L2 退化层：先用户显式钉选，再近轮热度（都不退化为空上下文）。
      await injectPinnedCards(
        content: content,
        primaryRef: primaryRef,
        messages: messages,
        markStage: markStage,
      );
      await injectHotCards(
        content: content,
        primaryRef: primaryRef,
        messages: messages,
        markStage: markStage,
        priorUserTexts: priorUserTexts,
      );
    }
    await injectParticipatingSettings(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await injectNegativeAssertions(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 「其他」开放容器（设定资料库第二批）：勾选参与诊断的条目注入。
  ///
  /// 用户逐条勾选 participate 后才注入（默认零注入）；克制预算
  /// （5 条封顶 + 每条正文 120 字截断，见 buildParticipatingSettingsContext）。
  Future<void> injectParticipatingSettings({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：与 hit/world 同类守卫——「参与诊断」段只在诊断轮注入，
    // 纯教学轮不进（语义即诊断语境，且每轮注入徒增 token、扰动缓存前缀）。
    if (!content.contains(kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _settingEntryRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final entries = await repo.listParticipating(chapter.manuscriptId);
      if (entries.isEmpty) return;
      final ctx = buildParticipatingSettingsContext(
        entries
            .map(
              (e) => (
                category: e.category,
                name: e.name,
                description: e.description,
              ),
            )
            .toList(),
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('自定义设定注入失败不阻断主流程', e, st);
    }
  }

  /// 分级供给 L1（设定资料库第二批）：正文命中实体的设定全量展开。
  ///
  /// 本轮正文/用户消息精确匹配人物名（name ∪ aliases）→ 该实体断言全量
  /// 展开；冷实体零注入 + 「设定库共 N 条」元信息（立项备忘 §2.3）。
  Future<bool> injectHitSettings({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (!content.contains(kDiagnosisRequestMarker)) return false;
    if (primaryRef?.refType != 'chapter') return false;
    final repo = _characterFactRepo;
    if (repo == null) return false;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return false;
      final characters = await repo.listCharacters(chapter.manuscriptId);
      if (characters.isEmpty) return false;
      // ADR-C106 A7：同 `MessageInjector._injectWorldSettingObservation`（留在
      // message_injector.dart 待第 2 批）——本轮 userText=content
      //（历史在注入后才追加，messages 此刻无 user 消息）。
      final userText = content;
      final hits = matchHitEntities(
        chapterContent: chapter.content,
        userText: userText,
        characters: characters,
      );
      final ctx = buildHitSettingsContext(
        hitNames: hits,
        characters: characters,
      );
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
        return true;
      }
    } catch (e, st) {
      _logSafeRun('设定命中展开失败不阻断主流程', e, st);
    }
    return false;
  }

  /// 分级供给 L2（用户钉选）：L1 无命中时的退化层。
  ///
  /// 学员钉住角色的核心断言名片注入（母备忘 §2.3：实体识别失败时
  /// 退到这里，不退化为空上下文）。仅 active 角色；降级不阻断。
  Future<void> injectPinnedCards({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final pinned = await repo.listPinned(chapter.manuscriptId);
      final ctx = buildPinnedCardsContext(pinned);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('钉选名片注入失败不阻断主流程', e, st);
    }
  }

  /// 分级供给 L2（热度驻留）：近 [kHotWindowMessages] 条学员消息中被
  /// 反复提及的人物 → Top N 名片（母备忘 §2.3：代词/昵称兜底）。
  ///
  /// 热度**无状态推导**（历史 user 消息即历史正文）；降级不阻断。
  Future<void> injectHotCards({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    List<String> priorUserTexts = const [],
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final characters = await repo.listCharacters(chapter.manuscriptId);
      if (characters.isEmpty) return;
      // ADR-C106 A7：热度不再从 messages 扫 user（注入时刻 messages 无 user，
      // 历史在注入后才追加）。改为「本轮 content + 下传的历史 user 文本」，
      // 仍按 kHotWindowMessages 截断（recent[0]=本轮，其后为更早历史）。
      final recent = <String>[
        if (content.trim().isNotEmpty) content,
        ...priorUserTexts.where((t) => t.trim().isNotEmpty),
      ].take(kHotWindowMessages).toList();
      final hotNames = computeHotEntities(
        recentUserTexts: recent,
        characters: characters,
      );
      final byName = {for (final c in characters) c.name: c};
      final hot = [
        for (final n in hotNames)
          if (byName[n] != null) byName[n]!,
      ];
      final ctx = buildHotCardsContext(hot);
      if (ctx != null) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('热度名片注入失败不阻断主流程', e, st);
    }
  }

  /// 设定资料库第二批：负断言注入（拒绝即负断言）。
  ///
  /// 学员在角色标签页勾选「参与诊断」的拒绝断言 → 以「这扇门不能开」形态
  /// 注入诊断上下文（防矛盾）。默认零注入，勾选才注入。
  Future<void> injectNegativeAssertions({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // ADR-C106 C4：诊断轮守卫（与 hit/world 同类）。
    if (!content.contains(kDiagnosisRequestMarker)) return;
    if (primaryRef?.refType != 'chapter') return;
    final repo = _characterFactRepo;
    if (repo == null) return;
    try {
      final chapter = await _chapterRepo.getChapter(primaryRef!.refId);
      if (chapter == null) return;
      final items = await repo.listNegativeAssertions(chapter.manuscriptId);
      if (items.isEmpty) return;
      final ctx = buildNegativeAssertionsContext([
        for (final (row, a) in items)
          NegativeFact(
            entity: row.name,
            attribute: a.attribute,
            value: a.value,
          ),
      ]);
      if (ctx.isNotEmpty) {
        markStage(BudgetStageNames.ruleDetectors);
        messages.add(ChatMessage(role: 'system', content: ctx));
      }
    } catch (e, st) {
      _logSafeRun('负断言注入失败不阻断主流程', e, st);
    }
  }
}
