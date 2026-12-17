// ─────────────────────────────────────────────────────────────
// message_injector_diagnosis — 诊断锁焦点裁决与结构化上下文支（C1-5 第 3 批下沉）
//
// 从 message_injector.dart 逐字位移：focus-resolver 6 项校验门控、arbiter
// 调用与结果封装、focus 拒绝原因注入、L3 结构化症候详情（文笔画像旁路路由 +
// B 档症候历史）、学员技能层级软引导，以及配套的历史/序号/来源映射私有 helper。
// 本批只改文件边界：不改行为 / 文案 / 判据 / 钉值 / 注入顺序。
// ─────────────────────────────────────────────────────────────
// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import 'package:writingcoach/config/shared_constants.dart' show FocusSwitch;
import 'package:writingcoach/config/token_budget_table.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/student_model_repository.dart';
import 'package:writingcoach/services/chat_context_builder.dart'
    show
        ActiveFocusContext,
        ActiveSyndromeView,
        FocusSource,
        SyndromeEvidence,
        buildStructuredSyndromeContext;
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/focus_resolver.dart' as focus;
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/style_technique_router.dart';
import 'package:writingcoach/services/syndrome_quote_marking.dart'
    show unverifiedQuotesOf;
import 'package:writingcoach/services/syndrome_skill_levels.dart';
import 'package:writingcoach/services/syndrome_tracker.dart';
import 'package:writingcoach/services/teaching_arbiter.dart';
import 'package:writingcoach/services/training_evaluator.dart';
import 'package:writingcoach/types/teaching_types.dart';

void _logSafeRun(String stage, Object e, StackTrace s) {
  debugPrint('[SafeRun] $stage: $e');
  ErrorHandler.instance.captureError(
    level: 'error',
    category: 'database',
    message: '[SafeRun] $stage: $e',
    stack: s.toString(),
  );
}

/// G-17 证据回读注入开关（2026-12-13 · 甲档 A 类 · **默认关闭**）。
///
/// `false` = 不注入证据：`evidenceMap` 恒 `null` ⇒ `buildEvidenceText` 恒返回 `''`，
/// 与改动前逐字一致（这也是本批夹具要证明的「开关关＝行为不变」）。
///
/// **打开它是另一件事，不在本批**：会改模型输入，可能扰动刚修好的 8 跑稳定性，
/// 须单独真机读数 + 另批裁定。届时还要同时把章正文喂到装配层（`chapterText`），
/// 否则过滤闸 fail-closed 仍会把 evidenceText 挡成空串。
const bool kEnableDiagnosisEvidenceInjection = false;

/// 诊断锁焦点解析结果（focus-resolver → 主流程）
class DiagnosisFocusResult {
  final String? activatedFocusId;
  final focus.FocusSource source;
  final String reason;
  final String? rejectReason;

  /// D3：arbiter 一次算好的 trainingInput（训练评估上下文复用，
  /// 避免重复调用 buildTrainingInputForActiveSyndrome；守「不触 R-027」边界）
  final EvaluationSummaryInput? trainingInput;

  const DiagnosisFocusResult({
    required this.activatedFocusId,
    required this.source,
    required this.reason,
    required this.rejectReason,
    this.trainingInput,
  });
}

/// 诊断锁持有者：接收编排器注入的仓储，承载焦点裁决、拒绝原因与 L3 结构化
/// 上下文段。MessageInjector 公开方法直接委托到本类，不另起转发壳。
class DiagnosisLockInjectionSupport {
  final DiagnosisRepository _diagnosisRepo;
  final StudentModelRepository _studentModelRepo;
  final SessionRepository _sessionRepo;

  /// 学员焦点消息解析回调（主文件持有纯函数 [resolveUserSyndromeFocus]，
  /// 经构造注入；解析失败留痕仍回主文件 _logSafeRun）。
  final String? Function(
    String content,
    List<ActiveProblemView> problems,
    String? recentText,
  )
  _parseUserFocus;

  DiagnosisLockInjectionSupport({
    required DiagnosisRepository diagnosisRepo,
    required StudentModelRepository studentModelRepo,
    required SessionRepository sessionRepo,
    required String? Function(
      String content,
      List<ActiveProblemView> problems,
      String? recentText,
    )
    parseUserFocus,
  }) : _diagnosisRepo = diagnosisRepo,
       _studentModelRepo = studentModelRepo,
       _sessionRepo = sessionRepo,
       _parseUserFocus = parseUserFocus;

  /// 6.1 focus-resolver 6 项校验门控
  Future<DiagnosisFocusResult> resolveTrainingFocus({
    required String sessionId,
    required String content,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required BeginnerLevel? beginnerLevel,
    String? trainingSyndromeId,
  }) async {
    final aiSuggestedFocusId = await _diagnosisRepo.getLatestTeachingFocus(
      sessionId,
    );
    final focusHistory = await _buildFocusHistory(sessionId);
    // ADR-C116 A2（v2）：directExplain 全貌清单只在 AI 上一条回复，messages 尚未追加历史，故自取会话库；失败返回 null 不阻断主流程。
    final recentText = await _recentAssistantListText(sessionId);
    final userFocusOverride = trainingSyndromeId?.isNotEmpty == true
        ? trainingSyndromeId
        : _parseUserFocus(content, activeProblems, recentText);
    final focusProblems = _toFocusProblems(activeProblems);
    final focusHistoryEntries = focusHistory
        .map(
          (h) => focus.FocusHistoryEntry(
            focusId: h.focusId,
            timestamp: h.timestamp,
          ),
        )
        .toList();
    final focusInput = focus.ResolveFocusInput(
      problems: focusProblems,
      aiSuggestedFocusId: aiSuggestedFocusId,
      userFocusOverride: userFocusOverride,
      subphase: currentSubphase,
      focusHistory: focusHistoryEntries,
      studentSkillLevel: skillLevelForBeginner(beginnerLevel),
    );
    return _invokeArbiterAndWrap(
      sessionId: sessionId,
      activeProblems: activeProblems,
      focusInput: focusInput,
    );
  }

  /// D3：调用 teaching_arbiter 并把结果包成 DiagnosisFocusResult（R-019 拆出）
  ///
  /// arbiter 内部按 3 阀顺序调；守「不触 R-027」边界——shouldTeach 字段
  /// 不闸门注入路径，仅作 trace + D3.5/D7 闸门预留位
  Future<DiagnosisFocusResult> _invokeArbiterAndWrap({
    required String sessionId,
    required List<ActiveProblemView> activeProblems,
    required focus.ResolveFocusInput focusInput,
  }) async {
    final arbitration = await arbitrate(
      ArbitrationInput(
        syndromes: _toSyndromes(activeProblems),
        focusInput: focusInput,
        studentModelRepo: _studentModelRepo,
        sessionId: sessionId,
        activeProblems: activeProblems,
        diagnosisRepo: _diagnosisRepo,
      ),
    );
    return DiagnosisFocusResult(
      activatedFocusId: arbitration.focusOutput.activatedFocusId,
      source: arbitration.focusOutput.source,
      reason: arbitration.focusOutput.reason,
      rejectReason: arbitration.focusOutput.rejectReason,
      trainingInput: arbitration.trainingInput,
    );
  }

  /// D3：ActiveProblemView → Syndrome 转换（供 shouldTriggerTeacherForDiagnosis）
  ///
  /// ActiveProblemView 不携带 evidence/explanation，但 shouldTriggerTeacherForDiagnosis
  /// 只看 severity + syndromes.length，缺字段不影响结果。
  List<Syndrome> _toSyndromes(List<ActiveProblemView> activeProblems) {
    return activeProblems
        .map(
          (p) => Syndrome(
            syndromeId: p.syndromeId,
            name: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            evidence: const [],
            explanation: '',
          ),
        )
        .toList();
  }

  /// ActiveProblemView → FocusProblem 转换（R-019 行数止血）
  List<FocusProblem> _toFocusProblems(List<ActiveProblemView> activeProblems) {
    return activeProblems
        .map(
          (p) => FocusProblem(
            syndromeId: p.syndromeId,
            syndromeName: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            confirmationStatus:
                ConfirmationStatus.fromString(p.confirmationStatus) ??
                ConfirmationStatus.suspected,
            status: 'active',
            confirmedAt: p.confirmedAt,
            // 治理续批第二批（2026-10-20 · R-027 批准）：形态两要素透传。
            formFactCount: p.formFactCount,
            formStructure: p.formStructure,
          ),
        )
        .toList();
  }

  /// 6.2：focus 拒绝原因注入
  void injectFocusRejectionContext({
    required List<ChatMessage> messages,
    required String? rejectReason,
  }) {
    if (rejectReason == null) return;
    messages.add(
      ChatMessage(role: 'system', content: '# Focus 切换提示\n\n$rejectReason'),
    );
  }

  /// 6.4：L3 结构化症候详情（含文笔画像旁路路由 + B 档症候历史注入）
  ///
  /// 内部 2 个 await（拉取 latestStyleProfile、症候历史追踪），其后
  /// routeStyleTechniques / formatStyleTechniqueSection /
  /// buildStructuredSyndromeContext / formatSyndromeHistory 全同步。
  Future<void> injectStructuredSyndromeContext({
    required String sessionId,
    required List<ActiveProblemView> activeProblems,
    required DiagnosisFocusResult focusResult,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    // P0-3：从 teaching_history 读最近质疑理由，带给 LLM（避免系统按同样依据再报同一条）。
    final disputeReasons = await _loadRecentDisputeReasons(sessionId);
    final activeSyndromeViews = _toSyndromeViews(
      activeProblems,
      disputeReasons,
    );
    // 文笔画像旁路路由（fire-and-forget try/catch——失败不阻断主流程）
    String? styleTechniqueSection;
    try {
      final latestStyleProfile = await _studentModelRepo
          .getLatestStyleProfile();
      final suggestion = routeStyleTechniques(
        styleProfile: latestStyleProfile,
        activeProblems: activeSyndromeViews,
        masteredTechniqueIds: deriveMasteredTechniqueIds(activeProblems),
        focusSyndromeId: focusResult.activatedFocusId,
      );
      styleTechniqueSection = formatStyleTechniqueSection(suggestion);
    } catch (e, st) {
      _logSafeRun('文笔画像旁路路由失败不阻断主流程', e, st);
    }
    final structuredContext = buildStructuredSyndromeContext(
      activeSyndromeViews,
      activeFocus: ActiveFocusContext(
        focusId: focusResult.activatedFocusId,
        source: _mapFocusSource(focusResult.source),
        reason: focusResult.reason,
      ),
      styleTechniqueSection: styleTechniqueSection,
      // G-17 旁路：开关关闭时恒 null ⇒ 与改动前逐字一致。
      evidenceMap: kEnableDiagnosisEvidenceInjection
          ? await _loadDiagnosisEvidenceMap(sessionId)
          : null,
    );
    markStage(BudgetStageNames.l3Structure);
    messages.add(ChatMessage(role: 'system', content: structuredContext));
    await _injectSyndromeHistory(sessionId, messages);
  }

  /// P0-3：读 teaching_history 最近 N 条 disputed 记录，提取 disputeReason 按 syndromeId 映射。
  /// 失败静默降级（不影响主注入链）。
  Future<Map<String, String>> _loadRecentDisputeReasons(
    String sessionId,
  ) async {
    try {
      final history = await _studentModelRepo.getTeachingHistory(sessionId);
      final result = <String, String>{};
      for (final rec in history) {
        if (rec['action'] != 'disputed') continue;
        final reason = rec['disputeReason'];
        if (reason is! String || reason.isEmpty) continue;
        final ids = rec['syndromes'];
        if (ids is List) {
          for (final id in ids) {
            if (id is String && id.isNotEmpty) result[id] = reason;
          }
        }
      }
      return result;
    } catch (_) {
      return <String, String>{};
    }
  }

  /// activeProblems（仓储视图）→ ActiveSyndromeView（上下文视图），
  /// 并把 P0-3 的质疑理由挂回对应症候（R-019 拆出，纯映射无副作用）。
  List<ActiveSyndromeView> _toSyndromeViews(
    List<ActiveProblemView> activeProblems,
    Map<String, String> disputeReasons,
  ) {
    return activeProblems
        .map(
          (p) => ActiveSyndromeView(
            syndromeId: p.syndromeId,
            syndromeName: p.syndromeName,
            severity: Severity.fromString(p.severity) ?? Severity.l2,
            confirmationStatus:
                ConfirmationStatus.fromString(p.confirmationStatus) ??
                ConfirmationStatus.suspected,
            disputeReason: disputeReasons[p.syndromeId],
          ),
        )
        .toList();
  }

  /// G-17 旁路：从 `diagnosis_results.syndromes` 回读证据，构 `evidenceMap`。
  ///
  /// **只在 [kEnableDiagnosisEvidenceInjection] 打开时被调用**；失败静默降级为
  /// `null`（回读是增强，不阻断主注入链 —— 与文笔画像旁路同一纪律）。
  ///
  /// 取数口径：`syndrome_id` 为键，`evidence` 兼容 List / 单个 String（与
  /// `DiagnosisRepository._evidenceConfidenceFor` 同一读法），空证据条目跳过。
  Future<Map<String, SyndromeEvidence>?> _loadDiagnosisEvidenceMap(
    String sessionId,
  ) async {
    try {
      final latest = await _diagnosisRepo.latestSyndromeMaps(sessionId);
      if (latest.isEmpty) return null;
      final map = <String, SyndromeEvidence>{};
      for (final s in latest) {
        final id = s['syndrome_id'] as String?;
        if (id == null || id.isEmpty) continue;
        final raw = s['evidence'];
        final evidence = raw is List
            ? raw.map((e) => e is String ? e : e.toString()).toList()
            : (raw is String && raw.trim().isNotEmpty
                  ? <String>[raw]
                  : const <String>[]);
        if (evidence.isEmpty) continue;
        map[id] = SyndromeEvidence(
          evidence: evidence,
          explanation: (s['explanation'] as String?) ?? '',
          // T-20261215-02：未核引文经 helper 取出，注入面先剔除；未测 ⇒ 空表回退现状。
          unverifiedEvidence: unverifiedQuotesOf(s),
        );
      }
      return map.isEmpty ? null : map;
    } catch (e, st) {
      _logSafeRun('G-17 证据回读失败不阻断主流程', e, st);
      return null;
    }
  }

  /// B 档：注入跨轮次症候历史（出现次数/趋势），让 AI 在回复中引用
  /// 「第 N 次出现 / 较上次好转」。加载失败静默——历史是增强不是依赖。
  Future<void> _injectSyndromeHistory(
    String sessionId,
    List<ChatMessage> messages,
  ) async {
    try {
      final tracker = SyndromeTracker(_diagnosisRepo);
      final tracked = await tracker.loadSyndromeTrends(sessionId);
      final section = formatSyndromeHistory(tracked);
      if (section.isEmpty) return;
      messages.add(ChatMessage(role: 'system', content: section));
    } catch (e, st) {
      _logSafeRun('症候历史注入失败不阻断主流程', e, st);
    }
  }

  /// 6.5：学员技能层级软引导
  void injectStudentSkillLevelGuidance({
    required BeginnerLevel? beginnerLevel,
    required List<ChatMessage> messages,
  }) {
    final studentSkillLevel = skillLevelForBeginner(beginnerLevel);
    if (studentSkillLevel == null) return;
    messages.add(
      ChatMessage(
        role: 'system',
        content:
            '# 学员技能层级\n\n'
            '学员当前技能层级：${studentSkillLevel.value} ${studentSkillLevel.label}。\n'
            '反馈建议：优先给当前层级+1 以内的问题做重点反馈；'
            '若诊断出更高层级的问题可以提及，但作为次要项，不要一次展开超出学员理解范围的内容。',
      ),
    );
  }

  /// 构建 focus 历史条目（从诊断历史提取最近 N 条 focus_id）
  Future<List<_FocusHistoryItem>> _buildFocusHistory(String sessionId) async {
    try {
      final diagnoses = await _diagnosisRepo.listDiagnosisHistory(sessionId);
      final threshold = FocusSwitch.threshold;
      final items = <_FocusHistoryItem>[];
      for (final d in diagnoses.take(threshold)) {
        final focusId = d.currentTeachingFocusId;
        if (focusId != null && focusId.isNotEmpty) {
          items.add(
            _FocusHistoryItem(focusId: focusId, timestamp: d.timestamp),
          );
        }
      }
      return items;
    } catch (e, st) {
      _logSafeRun('buildFocusHistory 失败', e, st);
      return [];
    }
  }

  /// ADR-C116 A2（v2）：取会话最近一条 assistant 消息文本。
  ///
  /// directExplain 全貌清单只出现在 AI 上一条回复中；注入编排时 messages
  /// 尚未追加历史（历史在 step 7 才拼上），故此处直取会话库。
  /// 读取失败静默返回 null（序数映射随之整体跳过，回退旧行为）。
  Future<String?> _recentAssistantListText(String sessionId) async {
    try {
      final messages = await _sessionRepo.listMessages(sessionId);
      for (var i = messages.length - 1; i >= 0; i--) {
        final m = messages[i];
        if (m.role == 'assistant') return m.content;
      }
      return null;
    } catch (e, st) {
      _logSafeRun('读取最近 assistant 清单失败不阻断主流程', e, st);
      return null;
    }
  }

  /// 映射 focus-resolver 的 FocusSource 到 chat_context_builder 的 FocusSource
  FocusSource _mapFocusSource(focus.FocusSource source) {
    switch (source) {
      case focus.FocusSource.aiSuggested:
        return FocusSource.aiSuggested;
      case focus.FocusSource.userOverride:
        return FocusSource.userOverride;
      case focus.FocusSource.fallback:
        return FocusSource.fallback;
      case focus.FocusSource.none:
        return FocusSource.none;
    }
  }
}

/// 内部 focus 历史条目
class _FocusHistoryItem {
  final String focusId;
  final int timestamp;
  const _FocusHistoryItem({required this.focusId, required this.timestamp});
}
