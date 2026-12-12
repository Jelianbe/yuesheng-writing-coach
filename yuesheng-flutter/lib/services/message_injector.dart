// MessageInjector — system 消息注入编排器（独立类）
// ADR-C74 批次 K-7 拆分重构产物。
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'message_injector_profile.dart';
import 'message_injector_setting.dart';
import 'message_injector_observation.dart';
import 'message_injector_hint.dart';
import 'message_injector_reference.dart';
import 'message_injector_review.dart';
import 'message_injector_diagnosis.dart';
import 'message_injector_training.dart';
import 'package:flutter/foundation.dart';

import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/contracts/material_capability.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/data/repositories/chapter_repository.dart';
import 'package:writingcoach/data/repositories/character_fact_repository.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/event_fact_repository.dart';
import 'package:writingcoach/data/repositories/manuscript_repository.dart';
import 'package:writingcoach/data/repositories/setting_entry_repository.dart';
import 'package:writingcoach/data/repositories/volume_repository.dart';
import 'package:writingcoach/data/repositories/outline_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/data/repositories/training_result_repository.dart';
import 'package:writingcoach/data/repositories/subplot_fact_repository.dart';
import 'package:writingcoach/data/repositories/world_fact_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/services/diagnosis_committer.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/types/teaching_types.dart';

/// 系统消息注入编排器
///
/// sendMessage 主流程中 5 个 system 消息注入步骤（5.0 学员画像 / 5.1 引用 /
/// 5.1.x 章节观察 / 5.2 附属文件 / 6 诊断锁）的独立持有者。
/// 通过 markStage 闭包参数与 chat_service 主链解耦，
/// 维持 sendMessage 主流程的整体节拍不变。
class MessageInjector {
  /// 设定注入支委托持有者：画像/教学计划延续见 message_injector_profile.dart，
  /// 大纲事实/设定命中展开见 message_injector_setting.dart。
  final ProfileInjectionSupport _profile;
  final SettingInjectionSupport _setting;

  /// 章节观察支委托持有者：世界事实闸门见 message_injector_world.dart，
  /// 章节观察段编排与各观察项见 message_injector_observation.dart。
  late final ChapterObservationInjectionSupport _observation;

  /// 尾部提示支委托持有者：意图向量/颗粒度/前提承接见 message_injector_hint.dart。
  final TrailingHintInjectionSupport _hint;

  /// 引用锚定支委托持有者：引用段装配与详情预载缓存见 message_injector_reference.dart。
  final ReferenceInjectionSupport _reference;

  /// 复习调度支委托持有者：FSRS 间隔重复段见 message_injector_review.dart。
  final ReviewScheduleInjectionSupport _review;

  /// 诊断锁支委托持有者：焦点裁决/结构化上下文见 message_injector_diagnosis.dart。
  late final DiagnosisLockInjectionSupport _diagnosis;

  /// 训练编排支委托持有者：介入级别/训练上下文/阶段总结卡见 message_injector_training.dart。
  final TrainingOrchestrationSupport _training;

  MessageInjector({
    required SessionRepository sessionRepo,
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required ReferenceCapability referenceRepo,
    required ChapterRepository chapterRepo,
    required ManuscriptRepository manuscriptRepo,
    VolumeRepository? volumeRepo,
    required DiagnosisCommitter diagnosisCommitter,
    required MaterialCapability material,
    CharacterFactRepository? characterFactRepo,
    EventFactRepository? eventFactRepo,
    SubplotFactRepository? subplotFactRepo,
    OutlineRepository? outlineRepo,
    WorldFactRepository? worldFactRepo,
    SettingEntryRepository? settingEntryRepo,
    TrainingResultRepository? trainingResultRepo,
  }) : _profile = ProfileInjectionSupport(
         sessionRepo: sessionRepo,
         diagnosisRepo: diagnosisRepo,
         studentModelRepo: studentModelRepo,
       ),
       _setting = SettingInjectionSupport(
         chapterRepo: chapterRepo,
         characterFactRepo: characterFactRepo,
         eventFactRepo: eventFactRepo,
         subplotFactRepo: subplotFactRepo,
         outlineRepo: outlineRepo,
         settingEntryRepo: settingEntryRepo,
         referenceRepo: referenceRepo,
         material: material,
         diagnosisCommitter: diagnosisCommitter,
       ),
       _hint = TrailingHintInjectionSupport(),
       _reference = ReferenceInjectionSupport(
         referenceRepo: referenceRepo,
         chapterRepo: chapterRepo,
         manuscriptRepo: manuscriptRepo,
         volumeRepo: volumeRepo,
       ),
       _review = ReviewScheduleInjectionSupport(
         diagnosisRepo: diagnosisRepo,
         studentModelRepo: studentModelRepo,
       ),
       _training = TrainingOrchestrationSupport(
         diagnosisRepo: diagnosisRepo,
         studentModelRepo: studentModelRepo,
         sessionRepo: sessionRepo,
         trainingResultRepo: trainingResultRepo,
       ) {
    _observation = ChapterObservationInjectionSupport(
      chapterRepo: chapterRepo,
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: studentModelRepo,
      characterFactRepo: characterFactRepo,
      eventFactRepo: eventFactRepo,
      subplotFactRepo: subplotFactRepo,
      diagnosisCommitter: diagnosisCommitter,
      worldFactRepo: worldFactRepo,
      setting: _setting,
    );
    _diagnosis = DiagnosisLockInjectionSupport(
      diagnosisRepo: diagnosisRepo,
      studentModelRepo: studentModelRepo,
      sessionRepo: sessionRepo,
      parseUserFocus: _parseUserFocusFromMessage,
    );
  }

  // ════════════════════════════════════════════════════════════════
  // 公开 API：5 个注入入口（每个 ≤ 50 行 R-019 硬上限）
  // ════════════════════════════════════════════════════════════════

  /// 5.0 学员画像 + 教学计划延续注入
  ///
  /// chat_service.dart 原 _injectProfileAndIntents L1112-L1184 = 73 行
  /// 按 R-019 已拆为 4 个 helper。
  ///
  /// ★ A-1（2026-09-15）：原第 3/4 项「意图向量 + 颗粒度」已迁出至
  /// [injectTrailingHints]（历史之后注入）。原因：这两项依赖**当前 user
  /// 消息内容**与会话滚动意图窗口，逐轮必变；在注入段中段会让其后所有
  /// 内容（含追加式历史、Live 约束）每轮全价 miss。真机实测：注入段第 3
  /// 项起错位 ⇒ 稳态每轮 miss 5.0–5.3k tokens。
  Future<void> injectProfileAndIntents({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _profile.injectStudentProfile(
      sessionId: sessionId,
      messages: messages,
      markStage: markStage,
    );
    await _profile.injectPreviousTeachingPlan(
      sessionId: sessionId,
      messages: messages,
    );
  }

  /// 5.0.3 A-1：每轮必变的意图/颗粒度提示（**历史之后**注入）。
  ///
  /// 前缀稳定契约：prompt 前缀必须逐轮逐字节相同才能命中上下文缓存。
  /// 本方法产出的两类提示都依赖当前 user 消息：
  ///   - 意图向量：`classifyUserIntent(content)` + 最近 3 次
  ///     意图滚动窗口 ⇒ 内容变 **或整项消失**（`compose` 返回 null）；
  ///   - 颗粒度：`detectReplyDetail(content)` 命中
  ///     长话短说/详细点信号时才有内容。
  /// 二者置于历史之后 ⇒ 前面的注入段 + Live + 历史全部保持前缀稳定。
  void injectTrailingHints({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
  }) {
    _hint.injectUserIntentVector(
      sessionId: sessionId,
      content: content,
      messages: messages,
    );
    _hint.injectReplyDetailGuidance(content: content, messages: messages);
    // T-20261110-13：P031 前提层承接（甲裁定）——题材关键词命中轮注入
    // 教学上下文（非诊断触发，G1 诊断优先判据在 premise_trigger 内）。
    _hint.injectPremiseTeaching(content: content, messages: messages);
    // A-1c：认知风格注文（消息级动态项）追加在历史之后——前缀保持稳定。
    final note = _profile.cognitiveStyleNote;
    if (note != null) {
      messages.add(ChatMessage(role: 'system', content: note));
    }
  }

  /// 5.1 引用内容注入（含 K-8 合并的 _preloadReferenceDetails）。
  ///
  /// 返回 primaryRef（5.2 附属文件注入推导 manuscriptId）+ chapterContent
  Future<({ReferenceItem? primaryRef, String? chapterContent})>
  injectReferences({
    required String sessionId,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    return _reference.injectReferences(
      sessionId: sessionId,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 5.1.8 / 5.1.9 / 5.2：大纲实体 + 事实协议 + 附属文件注入
  ///
  /// chat_service.dart 原 _injectOutlineFactsAndFiles L1252-L1340 = 89 行，
  /// 按 R-019 拆为 3 个 helper。
  Future<void> injectOutlineFactsAndFiles({
    required String content,
    required ReferenceItem? primaryRef,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    if (await _setting.injectEntityMemory(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
    )) {
      await _setting.injectEntityIndex(
        primaryRef: primaryRef,
        messages: messages,
      );
    }
    await _setting.injectFactProtocol(
      primaryRef: primaryRef,
      messages: messages,
    );
    await _setting.injectAttachedFiles(
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
  }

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
    await _observation.injectChapterObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
      priorUserTexts: priorUserTexts,
    );
  }

  /// P2-9：症候复习调度注入（FSRS 间隔重复，P3 档）。
  ///
  /// 兑现 P3 prompt 承诺（skills_advanced_outline_p4.dart「P3 复习调度」）：
  /// 为每个活跃症候计算复习间隔，到期/临期者注入优先处理指引。
  /// 无活跃症候或全部 fresh → 不注入（P3 指引：无到期则继续当前循环）。
  Future<void> injectReviewSchedule({
    required String sessionId,
    required TeachingPhase phase,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _review.injectReviewSchedule(
      sessionId: sessionId,
      phase: phase,
      messages: messages,
      markStage: markStage,
    );
  }

  /// 返回 trainingSyndromeId（X-1-7-2 训练记录用）；原 chat_service L841-L1108 按 R-019 拆为 6 个 helper。
  Future<String?> injectDiagnosisLock({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required BeginnerLevel? beginnerLevel,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
    String? trainingSyndromeId,
  }) async {
    // 显式 ID 先于空集早退；不在活跃集时只记账，不伪造上下文。
    if (trainingSyndromeId?.isNotEmpty == true &&
        !activeProblems.any((p) => p.syndromeId == trainingSyndromeId)) {
      return trainingSyndromeId;
    }
    if (activeProblems.isEmpty) return null;
    final focusResult = await _diagnosis.resolveTrainingFocus(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      beginnerLevel: beginnerLevel,
      trainingSyndromeId: trainingSyndromeId,
    );
    _diagnosis.injectFocusRejectionContext(
      messages: messages,
      rejectReason: focusResult.rejectReason,
    );
    await _training.evaluateActiveFocusProblem(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      focusResult: focusResult,
      messages: messages,
      markStage: markStage,
    );
    await _diagnosis.injectStructuredSyndromeContext(
      sessionId: sessionId,
      activeProblems: activeProblems,
      focusResult: focusResult,
      messages: messages,
      markStage: markStage,
    );
    _diagnosis.injectStudentSkillLevelGuidance(
      beginnerLevel: beginnerLevel,
      messages: messages,
    );
    return focusResult.activatedFocusId;
  }

  /// 阶段总结卡（B1）：某症候训练达标 mastered 时插入（公开，供外部诊断链路调用）
  ///
  /// 内部仍被 FSM 迁移写回路径调用（聚类 A 跟随 helper），
  /// 同时供 ChatService._handleTrainingResult 暂用（K-9 收尾后改由
  /// DiagnosisFlowHandler 持此引用，本类不再被 ChatService 委派）。
  Future<void> insertPhaseSummaryOnMastered(
    String sessionId,
    String syndromeId,
    String syndromeName,
    int trainingCount,
  ) async {
    await _training.insertPhaseSummaryOnMastered(
      sessionId,
      syndromeId,
      syndromeName,
      trainingCount,
    );
  }

  /// 从用户消息解析 focus 切换意图。
  ///
  /// ADR-C116 A2（v2）：旧 P 码显式正则保持优先不变；其后追加
  /// ① 从 AI 上一条 assistant 消息还原「序号→P码」映射（学员「第 N 个/条/项」，
  ///    与学员亲眼所见列表严格同源，不依赖 activeProblems 顺序）；
  /// ② 症候真名别名包含匹配（唯一命中才返回）。
  /// 解析决策整体下沉为纯函数 [resolveUserSyndromeFocus]；
  /// 返回 logReason（看似做选择但解析失败）时经 [_logSafeRun] 留痕——
  /// 此前静默回退 AI 建议、学员选择被替换且无任何痕迹（R-009 主权缺口）。
  String? _parseUserFocusFromMessage(
    String content,
    List<ActiveProblemView> activeProblems,
    String? recentAssistantText,
  ) {
    final r = resolveUserSyndromeFocus(
      content: content,
      activeProblems: activeProblems,
      recentAssistantText: recentAssistantText,
    );
    if (r.logReason != null) {
      _logSafeRun('学员焦点解析失败', r.logReason!, StackTrace.empty);
    }
    return r.focusId;
  }

  /// SafeRun 降级统一留痕（CR-53）。
  ///
  /// 本类的失败路径一律「不阻断主流程」——异常已被 catch 处理、不会上抛，
  /// 按 V1.4 P0-2 处置判据缺的是**留痕**不是捕获。此前只有 debugPrint，
  /// 而 release 构建不输出 → 生产环境这些降级全程静默、无法归因。
  /// 保留 debugPrint（开发期即时可见）+ captureError 落 error_logs。
  /// 同模式实现见 diagnosis_committer.dart:142 / diagnosis_flow_handler.dart:198
  /// —— 3 份分散实现本批先不抽公用 helper（ADR 待立），逐文件独立维护。
  void _logSafeRun(String stage, Object e, StackTrace s) {
    debugPrint('[SafeRun] $stage: $e');
    ErrorHandler.instance.captureError(
      level: 'error',
      category: 'database',
      message: '[SafeRun] $stage: $e',
      stack: s.toString(),
    );
  }
}

// ════════════════════════════════════════════════════════════════
// ADR-C116 A2（v2）：学员焦点选择序数/别名解析（纯函数，无仓储依赖）
// ════════════════════════════════════════════════════════════════

/// 学员焦点解析结果。
///
/// - focusId：命中的症候 P 码（null = 未命中，回退 AI 建议）。
/// - logReason：「看似学员在做选择但解析失败」的原因——调用方据此留痕；
///   null = 该消息根本不像焦点选择（常规对话，不留痕）。
typedef UserFocusResolution = ({String? focusId, String? logReason});

/// 解析学员本轮消息是否在做症候焦点选择（优先级按内容递增、互斥）：
///
/// 1. 旧 P 码显式正则优先（「先练 P005」），行为不变；P 码不在活跃集 → logReason。
/// 2. 序数映射：[recentAssistantText] 为 AI 上一条 assistant 消息（directExplain
///    全貌清单），逐行还原「序号→P码」；学员「第 N 个/条/项」→ map[N]；
///    越界或 P 码不在活跃集 → logReason。与学员亲眼所见列表严格同源，
///    不依赖 activeProblems 的 DB 排序（v2 自检定稿的前提）。
/// 3. 别名兜底：活跃症候真名作为子串出现在学员消息中，**唯一命中**才返回；
///    多命中 → logReason（多义不替学员决定）；零命中 = 不像选择，静默 null。
UserFocusResolution resolveUserSyndromeFocus({
  required String content,
  required List<ActiveProblemView> activeProblems,
  required String? recentAssistantText,
}) {
  final activeIds = activeProblems.map((p) => p.syndromeId).toSet();

  // ① 旧正则：显式 P 码优先（回归不变）
  final patterns = [
    RegExp(r'我想?先?(?:解决|练|练习|练练|练一下)\s*(P\d+)', caseSensitive: false),
    RegExp(r'先?(?:解决|练|练习|练练|练一下)(?:一练)?\s*(P\d+)', caseSensitive: false),
    RegExp(r'(?:聚焦|专注|主攻|重点练)\s*(P\d+)', caseSensitive: false),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(content);
    if (match != null && match.groupCount >= 1) {
      final id = match.group(1)!.toUpperCase();
      if (activeIds.contains(id)) return (focusId: id, logReason: null);
      return (focusId: null, logReason: 'P 码 $id 不在活跃症候集');
    }
  }

  // ② 序数映射（仅当 AI 上一条消息还原出编号清单时生效）
  final ordinalMap = parseSyndromeOrdinalList(recentAssistantText);
  if (ordinalMap.isNotEmpty) {
    final n = parseOrdinalNumber(content);
    if (n != null) {
      final mapped = ordinalMap[n];
      if (mapped != null && activeIds.contains(mapped)) {
        return (focusId: mapped, logReason: null);
      }
      return (focusId: null, logReason: '序数第$n 越界或 P 码不在活跃症候集');
    }
  }

  // ③ 别名包含匹配（唯一命中才返回）
  final nameHits = activeProblems
      .where(
        (p) =>
            p.syndromeName.trim().isNotEmpty &&
            content.contains(p.syndromeName),
      )
      .map((p) => p.syndromeId)
      .toList();
  if (nameHits.length == 1) return (focusId: nameHits.single, logReason: null);
  if (nameHits.length > 1) {
    return (focusId: null, logReason: '别名多命中：${nameHits.join(',')}');
  }
  return (focusId: null, logReason: null);
}

/// 从 AI 全貌清单文本逐行解析「序号. [P码] 名称」→ 1-based 序号→P码 映射。
///
/// 对应 prompt 格式（chat_service directExplain，本函数不改 prompt）：
/// `1. [P005] 名称——落在哪句`。行首容忍空白；分隔符 `.` 或 `、` 均接受。
Map<int, String> parseSyndromeOrdinalList(String? text) {
  if (text == null || text.isEmpty) return const {};
  final result = <int, String>{};
  final lineReg = RegExp(r'^\s*(\d+)[.、]\s*\[(P\d+)\]', caseSensitive: false);
  for (final line in const LineSplitter().convert(text)) {
    final m = lineReg.firstMatch(line);
    if (m == null) continue;
    final n = int.tryParse(m.group(1)!);
    if (n == null || n <= 0) continue;
    result[n] = m.group(2)!.toUpperCase();
  }
  return result;
}

/// 从学员消息提取「第 N」序数：阿拉伯数字 + 中文数字（一~九十九）。
int? parseOrdinalNumber(String content) {
  final m = RegExp(
    r'第\s*(\d+|[一二两三四五六七八九十]+)\s*(?:个|条|项|点|种|样)?',
  ).firstMatch(content);
  if (m == null) return null;
  final raw = m.group(1)!;
  final arabic = int.tryParse(raw);
  if (arabic != null) return arabic;
  return _chineseNumeralToInt(raw);
}

const Map<String, int> _kChineseDigitValue = {
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
};

int? _chineseNumeralToInt(String raw) {
  if (raw == '十') return 10;
  if (raw.length == 1) return _kChineseDigitValue[raw];
  final idx = raw.indexOf('十');
  if (idx < 0) return null;
  final tens = idx == 0 ? 1 : _kChineseDigitValue[raw[idx - 1]];
  final ones = idx == raw.length - 1 ? 0 : _kChineseDigitValue[raw[idx + 1]];
  if (tens == null || ones == null) return null;
  return tens * 10 + ones;
}
