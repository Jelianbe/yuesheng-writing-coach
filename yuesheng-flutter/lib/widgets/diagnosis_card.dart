// ─────────────────────────────────────────────────────────────
// DiagnosisCard — 诊断结果卡片
//
// 复刻 RN components/diagnosis/DiagnosisCard.tsx
// 核心职责：
//   1. 展示本次诊断概览（问题数 + 信心）
//   2. 标签行：症候名 + 矿物色严重度（L1/L2/L3）+ 教学状态色点（批次 45：对齐 RN SyndromeTag P0-3）
//   3. 展开/收起：展开后显示症候详情块 + 改写建议块
//   4. 空态：syndromes=0 显示"本次未发现显著问题"
//
// 视觉规范（月色竹青）：
//   - 卡片：#F2F4F2 + 圆角 12 + 左 4dp 竹青色条（ClipRRect 方案）
//   - Header：#F2F4F2 + 深字 #2D3142 + 点分隔问题数/信心
//   - 严重度矿物色：L1=#E8F0EE（竹青淡）/ L2=#F5E6B8（矿物黄）/ L3=#E8C5C5（矿物红）
//   - 症候详情块：左严重度色条 + 证据斜体引用 + 改写建议（品牌竹青条 #E8F0EE）
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_motion.dart';
import '../config/app_palette.dart';
import '../config/app_theme.dart';
import '../config/svc_copy.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/edit_diff_event_repository.dart';
import '../providers/app_providers.dart';
import '../providers/session_providers.dart';
import '../services/decode_guard.dart';
import '../services/discovery_card_payload.dart';
import '../services/interaction_event_service.dart'
    show InteractionEventService;
import '../services/message_card_service.dart';
import '../services/student_profile_compute.dart';
import '../services/syndrome_registry.dart';
import '../services/syndrome_tracker.dart';
import '../services/teaching_state_cache.dart';
import '../theme/app_typography.dart';
import '../types/teaching_types.dart';
import 'diagnosis_card_chips.dart';
import 'diagnosis_card_parts.dart';
import 'diagnosis_card_reasoning.dart';
import 'diagnosis_card_sections.dart';
import 'diagnosis_card_support.dart';
import 'diagnosis_detail_section.dart';
import 'discovery_folded_section.dart';
import 'excluded_folded_section.dart';
import 'm2_recall_bar.dart';
import 'syndrome_confirmation_bar.dart';
import 'syndrome_detail_modal.dart';
import 'yue_sheet.dart';

// 公开标签真源下沉至 diagnosis_card_support.dart；此处再导出，供既有外部
// widget（诊断观察项 / 详情弹层表达式 / 尾部纯文本段）按原 import 复用。
export 'diagnosis_card_support.dart';

class DiagnosisCard extends ConsumerStatefulWidget {
  final int syndromeCount;
  final List<DiagnosisSyndromeCard> syndromes;
  final List<String> suggestedActions;
  final double confidence;
  final bool defaultExpanded;

  /// 本轮教学焦点理由（teaching_plan.focus_reason，批次 D-B）。数据来源：`DiagnosisResultCardPayload
  /// .focusReason` ← `ParsedDiagnosis.focusReason` ← AI 输出的 `teaching_plan.focus_reason`；
  /// 为空时「诊断依据」链不含「归因」步骤——不编造理由。
  final String? focusReason;

  /// D5-B：所属会话 ID。非空时每个症候详情块底部渲染确认栏
  /// （对齐 RN DiagnosisConfirmationBar：认同/部分认同/不认同）
  final String? sessionId;

  /// ADR-C132 批3（anchor_ack）：诊断所属章节 ID（埋点「确认指认」用）。
  /// 未传时按 sessionId 反查（见 _DiagnosisCardState._chapterId）。
  final String? chapterId;

  /// ADR-C132 批3（anchor_ack）：诊断消息 ID（埋点关联触发反馈用）。
  final String? messageId;

  /// ADR-0006：整体判定（结构完整度诊断，非文学打分）。null = 不渲染整体
  /// 判定区（协议未输出 / H-3 coverage 缺失）。呈现规则：verdict + 覆盖度 +
  /// reasons + keep + priority，**无分数**。
  final OverallDiagnosis? overall;

  /// W-22 G1：本轮教学焦点候选（整合层 A3 产物接用户侧）。null/空 = 本轮无
  /// 候选 ⇒ 候选区不渲染（不造空区）。操作落点见 `_switchFocusTo`
  /// （改选 = 对目标症候 confirmDiagnosis，severity 传该行现值 ⇒ 零升级）。
  final List<FocusCandidateCard>? focusCandidates;

  /// W-49：本轮问题的根因分析（轮次级，一段话）。与单症候的 `explanation`
  /// （「为什么被判定存在」）**语义不同**——此处是**整轮问题的成因**；
  /// null / 空串 ⇒ 不渲染。
  final String? rootCauseAnalysis;

  /// W-49：本轮反馈总结（轮次级，一段话）。null / 空串 ⇒ 不渲染。
  final String? feedbackSummary;

  /// T-20261024-05 批2：本轮"考虑过但未报出"的相近症候（轮次级）。空列表 ⇒
  /// 不渲染「本轮还考虑过」区（不造空区）。渲染时 syndrome_id 反查注册表取名。
  final List<ParsedExclusion> excluded;

  /// T-20261105-03：下一步重点（`next_focus` 透传，**已有数据接线**非新造）；null / 空串 ⇒ 不渲染该行。
  final String? nextFocus;

  /// S3（T-20261108-02 · R-027 已批）：出口三「本次未归类」折叠条数据。
  /// null = 本轮未走到发现层（短文单次链路 / 旧消息）⇒ 折叠条整体不渲染（S0）。
  final DiscoverySectionCard? discovery;

  const DiagnosisCard({
    super.key,
    required this.syndromeCount,
    required this.syndromes,
    required this.suggestedActions,
    required this.confidence,
    this.defaultExpanded = false,
    this.focusReason,
    this.sessionId,
    this.chapterId,
    this.messageId,
    this.overall,
    this.focusCandidates,
    this.rootCauseAnalysis,
    this.feedbackSummary,
    this.excluded = const [],
    this.nextFocus,
    this.discovery,
  });

  /// 便利构造：从 Message.content 的 JSON 解析 payload 渲染
  /// 由 MessageList message_type='diagnosis_result' 分支直接调用
  static DiagnosisCard fromMessageContent(
    String content, {
    Key? key,
    String? sessionId,
    String? messageId,
  }) {
    try {
      final payload = DiagnosisResultCardPayload.fromJson(
        jsonDecode(content) as Map<String, dynamic>,
      );
      return DiagnosisCard(
        key: key,
        syndromeCount: payload.syndromeCount,
        syndromes: payload.syndromes,
        suggestedActions: payload.suggestedActions,
        confidence: payload.confidence,
        focusReason: payload.focusReason,
        sessionId: sessionId,
        messageId: messageId,
        overall: payload.overall,
        focusCandidates: payload.focusCandidates,
        // W-49：轮次级两字段（旧消息 JSON 无这两个 key ⇒ 为 null ⇒ 不渲染）。
        rootCauseAnalysis: payload.rootCauseAnalysis,
        feedbackSummary: payload.feedbackSummary,
        nextFocus: payload.nextFocus,
        // T-20261024-05 批2：旧消息 JSON 无 excluded key ⇒ 默认 const [] ⇒ 不渲染。
        excluded: payload.excluded,
        // S3：旧消息 JSON 无 discovery key ⇒ null ⇒ S0 不渲染。
        discovery: payload.discovery,
      );
    } catch (_) {
      // 兜底：空诊断卡
      return DiagnosisCard(
        key: key,
        syndromeCount: 0,
        syndromes: const [],
        suggestedActions: const [],
        confidence: 0.0,
        sessionId: sessionId,
        messageId: messageId,
      );
    }
  }

  @override
  ConsumerState<DiagnosisCard> createState() => _DiagnosisCardState();
}

class _DiagnosisCardState extends ConsumerState<DiagnosisCard>
    with SingleTickerProviderStateMixin {
  late bool _expanded = widget.defaultExpanded;
  late final AnimationController _expandAnim;

  /// 症候ID → 教学状态（批次 45 对齐 RN：sessionId 非空时加载画像聚合着色色点）
  Map<String, TeachingState> _teachingStates = const {};

  /// 症候ID → 跨轮次追踪（出现次数/趋势；异步加载失败静默回退空 map）。
  Map<String, SyndromeTracked> _trends = const {};

  /// ADR-C132 批3（anchor_ack）：诊断所属章节 ID（未显式传入时按
  /// sessionId 反查）；空 = 埋点不可用（卡片渲染不受影响）。
  String _chapterId = '';

  /// 已确认指认的证据文本集合（会话级确认态，只读内存，不跨轮次）。
  final Set<String> _acknowledgedEvidence = {};

  /// T-20261030-02：往轮排除记录（按轮分组、最近轮在上）。空 = 无往轮或
  /// 读失败（失败静默、留痕；本轮折叠行照常显示）。
  List<ExcludedRoundGroup> _historyExcluded = const [];

  @override
  void initState() {
    super.initState();
    _loadTeachingStates();
    _loadTrends();
    _resolveChapterId();
    _loadHistoryExcluded();
  }

  /// T-20261030-02：读会话内往轮排除记录（复用 30-01 的 `excludedOf`，
  /// 零新查询路径）。轮次号 = 会话内时间升序第 N 行（1 起）；本轮按
  /// `messageId` 剔除；只分不并（不做跨轮去重）。
  /// 失败：历史段整体不渲染（本轮仍显示），debugPrint 留痕（R-028）。
  Future<void> _loadHistoryExcluded() async {
    final sessionId = widget.sessionId;
    final messageId = widget.messageId;
    if (sessionId == null || messageId == null || messageId.isEmpty) return;
    try {
      final repo = DiagnosisRepository(ref.read(appDatabaseProvider));
      final rows = await repo.getAllDiagnosisRows(sessionId: sessionId);
      final currentIndex = rows.lastIndexWhere((r) => r.messageId == messageId);
      final groups = <ExcludedRoundGroup>[];
      for (var i = rows.length - 1; i >= 0; i--) {
        if (i == currentIndex) continue;
        final items = repo.excludedOf(rows[i]);
        if (items.isEmpty) continue;
        groups.add(ExcludedRoundGroup(roundNumber: i + 1, items: items));
      }
      if (!mounted) return;
      setState(() => _historyExcluded = groups);
    } catch (e) {
      debugPrint('[diagnosis_card] 往轮排除记录读取失败（历史段不渲染）: $e');
    }
  }

  /// ADR-C132 批3：章节 ID 反查（session → chapter）。失败静默留 ''。
  Future<void> _resolveChapterId() async {
    if (widget.chapterId != null && widget.chapterId!.isNotEmpty) {
      _chapterId = widget.chapterId!;
      return;
    }
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty) return;
    try {
      final db = ref.read(appDatabaseProvider);
      final row = await (db.select(
        db.sessions,
      )..where((t) => t.id.equals(sid))).getSingleOrNull();
      if (!mounted) return;
      final resolved = row?.chapterId ?? '';
      // ★ 2026-11-23（§4-551）：写回必须自触发重建。
      //   本方法是**异步反查**，而依赖 `_chapterId` 的「确认指认」入口在
      //   `_buildSyndromeBlock`（判 `_chapterId.isNotEmpty`）。原先只赋值不
      //   setState ⇒ 该入口只能靠**其它**异步任务（`_loadTeachingStates` /
      //   `_loadTrends` / `_loadHistoryExcluded`）的 setState 顺带刷出来。
      //   ⇒ 这是**隐式依赖**：当前三条任务正常路径都会 setState，故现象不显
      //   （2026-11-23 实测：首次展开即 `确认指认可见=true`）；但任一条提前
      //   return（`sessionId == null`）或被 catch 吞错时，入口就退化为不出现，
      //   且**无任何日志**——排查成本远高于这 4 行。
      //   注意：本条**不是**「用户必然看不到」的缺陷修复，是拆掉隐式时序耦合。
      if (resolved == _chapterId) return;
      if (resolved == _chapterId) return;
      setState(() => _chapterId = resolved);
    } catch (_) {
      // 反查失败不阻断卡片渲染（埋点降级为不可用）。
    }
  }

  /// ADR-C132 批3（anchor_ack）：确认指认一条证据 → 记录事件。
  /// 失败仅 debugPrint 留痕，绝不阻断 UI。
  Future<void> _acknowledgeEvidence(String evidenceText) async {
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty || _chapterId.isEmpty) return;
    setState(() => _acknowledgedEvidence.add(evidenceText));
    try {
      await EditDiffEventRepository(
        ref.read(appDatabaseProvider),
      ).recordAnchorAcknowledged(
        sessionId: sid,
        chapterId: _chapterId,
        messageId: widget.messageId,
        anchorText: evidenceText,
      );
      // 批十六（§4-513 续）：云端埋点 anchor_ack——本地落库成功后恰 1 次；
      // 只传结构化标识，不传稿件文本（对齐 web 隐私口径）；失败不阻断。
      InteractionEventService.record(
        eventType: 'anchor_ack',
        payload: <String, Object?>{
          'chapter_id': _chapterId,
          'message_id': widget.messageId ?? '',
        },
        sessionTag: sid,
      );
    } catch (e) {
      debugPrint('[edit_diff] anchor_ack 埋点失败（不阻断）: $e');
    }
  }

  /// 加载跨轮次症候追踪（复用 SyndromeTracker.loadSyndromeTrends，
  /// 与详情弹层同源；会话级无缓存、量小，直接查库）。
  Future<void> _loadTrends() async {
    final sessionId = widget.sessionId;
    if (sessionId == null) return;
    try {
      final tracker = SyndromeTracker(
        DiagnosisRepository(ref.read(appDatabaseProvider)),
      );
      final trends = await tracker.loadSyndromeTrends(sessionId);
      if (!mounted) return;
      setState(() {
        _trends = {for (final t in trends) t.syndromeId: t};
      });
    } catch (_) {
      // 加载失败静默（角标/趋势行不显示）
    }
  }

  // 批次6（6.1）：prefers-reduced-motion —— 展开动画时长按系统设置归零。
  // controller 在 didChangeDependencies 创建（首次），可安全读取 MediaQuery。
  bool _animControllerInitialized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_animControllerInitialized) {
      _animControllerInitialized = true;
      _expandAnim = AnimationController(
        vsync: this,
        value: _expanded ? 1.0 : 0.0,
        // 批次69：动效节奏统一——时长收敛到 AppMotion 令牌
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : AppMotion.durationStandard,
      );
    }
  }

  /// 异步加载画像聚合的教学状态（复用 computeSyndromeProfile，与画像页同源）。
  /// 失败静默（色点回退严重度色，不阻断卡片渲染）。
  /// 批次54：会话级缓存——命中直接复用，滚动回收重建不再重复查库；
  /// 新诊断落库时 DiagnosisRepository.commitDiagnosis 已显式失效缓存。
  Future<void> _loadTeachingStates() async {
    final sessionId = widget.sessionId;
    if (sessionId == null) return;
    final cached = readCachedTeachingStates(sessionId);
    if (cached != null) {
      if (!mounted) return;
      setState(() => _teachingStates = cached);
      return;
    }
    try {
      final repo = DiagnosisRepository(ref.read(appDatabaseProvider));
      final entries = await repo.getAllDiagnoses(sessionId: sessionId);
      final profile = computeSyndromeProfile(entries);
      final states = {
        for (final entry in profile.entries)
          entry.key: entry.value.teachingState,
      };
      writeCachedTeachingStates(sessionId, states);
      if (!mounted) return;
      setState(() => _teachingStates = states);
    } catch (_) {
      // 加载失败回退严重度色（静默）
    }
  }

  @override
  void dispose() {
    _expandAnim.dispose();
    super.dispose();
  }

  void _toggleExpanded() {
    setState(() {
      _expanded = !_expanded;
      if (_expanded) {
        _expandAnim.forward();
      } else {
        _expandAnim.reverse();
      }
    });
  }

  SeverityConfig _sev(String s) => severityConfigFor(context.palette, s);

  @override
  Widget build(BuildContext context) {
    // 卡片：#F2F4F2 + 左 4dp 竹青条
    return Container(
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          decoration: BoxDecoration(
            color: context.palette.surface,
            border: Border.fromBorderSide(
              BorderSide(color: context.palette.border),
            ),
          ),
          child: Row(children: [Expanded(child: _buildCardBody())]),
        ),
      ),
    );
  }

  /// 卡片主体：Header + 标签行 + 展开详情（R-019 清偿拆出）。
  Widget _buildCardBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiagnosisHeader(
          syndromeCount: widget.syndromeCount,
          expandAnim: _expandAnim,
          onTap: _toggleExpanded,
        ),
        _buildTagRow(),
        // T-20261024-05 批2 / T-20261030-02：「本轮还考虑过」默认折叠成一行，往轮只分不并。
        ExcludedFoldedSection(
          excluded: widget.excluded,
          history: _historyExcluded,
        ),
        // S3（R-027 已批）：「本次未归类」折叠条；discovery null（短文/旧消息）⇒ S0 不渲染。
        DiscoveryFoldedSection(section: widget.discovery),
        // P1-7：常驻弱提示——条目≠总评（prompt 写给模型听，UI 若渲染成
        // 「严重度评估」会被当成整篇总评）。
        const DiagnosisNotOverallHint(),
        // ADR-0006：整体判定区（结构完整度诊断，非文学打分），置 P1-7 上方：
        // 该提示的「总评」指逐条症候清单，本区是结构画像结论，语义不矛盾。
        DiagnosisOverallSection(overall: widget.overall),
        _buildExpandedSection(),
      ],
    );
  }

  /// 展开区（R-019 从 [_buildCardBody] 拆出：SizeTransition 动画块内聚，纯搬运）。
  Widget _buildExpandedSection() {
    return SizeTransition(
      sizeFactor: CurvedAnimation(
        parent: _expandAnim,
        curve: AppMotion.curveFade,
      ),
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        child: Column(
          children: [
            Divider(height: 1, color: context.palette.border),
            const SizedBox(height: 12),
            DiagnosisReasoningSection(
              syndromes: widget.syndromes,
              suggestedActions: widget.suggestedActions,
              focusReason: widget.focusReason,
              rootCauseAnalysis: widget.rootCauseAnalysis,
            ),
            const SizedBox(height: 12),
            DiagnosisLogicChainHint(syndromes: widget.syndromes),
            _buildSyndromesDetail(),
            // W-22 G1/G3：候选焦点区（位置口径见 _focusCandidatesSlots）。
            ..._focusCandidatesSlots(),
            if (widget.suggestedActions.isNotEmpty) ...[
              const SizedBox(height: 16),
              DiagnosisRewriteBlock(suggestedActions: widget.suggestedActions),
            ],
            // W-49：本轮小结（轮次级收束话语），置于展开区末尾、读者层弱提示之前。
            ..._buildTailSlots(),
          ],
        ),
      ),
    );
  }

  /// 展开区尾部插槽（R-019 清偿：W-49 加「本轮小结」后 [_buildCardBody] 逼近 50 行阈值，
  /// 故把尾部两段 spread 化）。顺序口径：本轮小结（轮次级收束）在前，读者层弱提示（恒显）在后 ——
  /// 先看完「诊断了什么 / 为什么」，再读总结，最后才是边界声明。
  List<Widget> _buildTailSlots() {
    return [
      DiagnosisNextFocusLine(nextFocus: widget.nextFocus),
      DiagnosisFeedbackSummaryBlock(feedbackSummary: widget.feedbackSummary),
      // 读者层弱提示：题材/受众/可读性超出文本诊断范围，恒显在详情末尾。
      const DiagnosisReaderLayerHint(),
    ];
  }

  // ── W-22 G1/G3：候选焦点区（整合层 A3 候选的用户侧权力入口）──

  /// 候选区插槽（R-019 清偿：_buildCardBody spread 化）。位置口径 =
  /// 症候详情之后——学员先看到「诊断了什么」，再面对「系统建议把哪个
  /// 设为焦点，你认不认/改不改」；无候选返回空列表（不造空区）。
  List<Widget> _focusCandidatesSlots() {
    final candidates = widget.focusCandidates;
    if (candidates == null || candidates.isEmpty) return const [];
    return [_buildFocusCandidatesSection()];
  }

  /// 已切换的候选 ID（防重复点击；本卡会话内有效，不跨轮次——与
  /// `_acknowledgedEvidence` 同款会话级内存语义）。
  String? _switchedFocusId;

  /// 候选区：由调用方保证非空（build 处 `if` 门控），此处直接构造
  /// （返回非空 Widget，免 spread 判空）。
  Widget _buildFocusCandidatesSection() {
    final candidates = widget.focusCandidates!;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '候选焦点',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '下面几处，是从你的稿子里找到的。'
            '最终练哪个，由你定。',
            style: context.text.caption,
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final c in candidates) _buildCandidateRow(c),
        ],
      ),
    );
  }

  /// 单个候选行：名称 + 评分分解说明（截断不改写——R-009 不替用户/系统
  /// 改写原文口径同 `_focusReasonText`）+「选为焦点」按钮。
  Widget _buildCandidateRow(FocusCandidateCard candidate) {
    final switched = _switchedFocusId == candidate.syndromeId;
    final rationale = candidate.rationale.trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  candidate.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.palette.textDeep,
                  ),
                ),
                if (rationale.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    rationale.length <= 120
                        ? rationale
                        : '${rationale.substring(0, 120)}…',
                    style: context.text.caption,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          _buildCandidateSwitchButton(candidate, switched: switched),
        ],
      ),
    );
  }

  Widget _buildCandidateSwitchButton(
    FocusCandidateCard candidate, {
    required bool switched,
  }) {
    return TextButton(
      style: TextButton.styleFrom(
        backgroundColor: switched
            ? context.palette.primary
            : context.palette.background,
        foregroundColor: switched
            ? context.palette.onPrimary
            : context.palette.l2Text,
        side: switched ? null : BorderSide(color: context.palette.l2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        minimumSize: const Size(0, 32),
      ),
      onPressed: switched ? null : () => _switchFocusTo(candidate),
      child: Text(
        switched ? '已选为焦点' : '选为焦点',
        style: const TextStyle(fontSize: 12),
      ),
    );
  }

  /// 改选落点（设计批 §6.2）：对目标症候 `confirmDiagnosis`，severity 传
  /// **该行当前值** ⇒ repo 的 CASE WHEN 升级语句零变化（不借道升级）；
  /// focus_resolver fallback 优先级 1（confirmed + active）下一轮即选中它。
  ///
  /// 施工期修正三（对照设计批 §6.2「按钮禁用」）：池状态改为**点击时校验**
  /// ——预查需异步态且按钮态闪烁；点击校验同样无死按钮（不在池有明确
  /// 反馈），且省一次 initState 异步加载。
  Future<void> _switchFocusTo(FocusCandidateCard candidate) async {
    final sid = widget.sessionId;
    if (sid == null || sid.isEmpty) return;
    setState(() => _switchedFocusId = candidate.syndromeId);
    final service = ref.read(diagnosisServiceProvider);
    try {
      final row = await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).getActiveProblem(sid, candidate.syndromeId);
      if (row == null) {
        // 不在活跃池（resolved/历史症候）⇒ 不可改选，明确反馈（不静默失败）。
        if (mounted) {
          setState(() => _switchedFocusId = null);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${candidate.name} 当前不在活跃问题列表，暂不能选为焦点')),
          );
        }
        return;
      }
      await service.confirmDiagnosis(
        sid,
        candidate.syndromeId,
        candidate.name,
        Severity.fromString(row.severity) ?? Severity.l1,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已把焦点切换为 ${candidate.name}，下一轮对话起生效')),
        );
      }
    } catch (e, st) {
      logSilentDegrade(operation: 'switchFocusTo', error: e, stack: st);
      if (mounted) {
        setState(() => _switchedFocusId = null);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(kOperationFailed('切换焦点'))));
      }
    }
  }

  // ── 标签行：症候名 + 矿物色严重度 chip ──
  Widget _buildTagRow() {
    if (widget.syndromes.isEmpty) {
      return const SyndromeTagEmptyHint();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: widget.syndromes.map(_buildSyndromeChip).toList(),
      ),
    );
  }

  /// 单个症候 chip：色点 + 名 + 严重度（R-019 清偿拆出）。
  Widget _buildSyndromeChip(DiagnosisSyndromeCard s) {
    final cfg = _sev(s.severity);
    // 批次 45：教学状态存在时色点优先显示教学状态色（对齐 RN SyndromeTag P0-3）
    final teachingState = _teachingStates[s.syndromeId];
    return SyndromeTagChip(
      syndrome: s,
      severityConfig: cfg,
      teachingState: teachingState,
      occurrenceCount: _trends[s.syndromeId]?.occurrenceCount ?? 0,
      onTap: widget.sessionId != null ? () => _openSyndromeDetail(s) : null,
    );
  }

  /// 症候 chip 点击：加载跨轮次追踪 → 打开详情弹层（对齐 RN debugTriggerSyndromeDetail）
  Future<void> _openSyndromeDetail(DiagnosisSyndromeCard s) async {
    final sessionId = widget.sessionId;
    if (sessionId == null || !mounted) return;
    final tracker = SyndromeTracker(
      DiagnosisRepository(ref.read(appDatabaseProvider)),
    );
    final trends = await tracker.loadSyndromeTrends(sessionId);
    if (!mounted) return;
    final tracked = trends
        .where((t) => t.syndromeId == s.syndromeId)
        .firstOrNull;
    if (tracked == null) {
      // 批次80 M2：新症候无跨轮次追踪数据 → 轻提示而非静默（修复前点击无反应）
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('暂无该症候的追踪记录')));
      }
      return;
    }
    await showYueModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SyndromeDetailModal(syndrome: tracked),
    );
  }

  // ── 症候详情块：每块左色条 + 标签 + 证据 + 说明 ──
  Widget _buildSyndromesDetail() {
    if (widget.syndromes.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Text(CardText.emptyHint, style: context.text.subBody),
      );
    }

    // ADR-C146：按呈现分组（描写/剧情/角色/逻辑）分组展示，替换原先
    // 「按 severity 粗分」（L2/L3=结构层、L1=笔误/用词层）的伪分类。
    // 分组由 syndrome_id 静态反查 presentationGroup，模型不输出此字段。
    // 未收录号（反查 null）兜底归入「描写」组，保证不丢条目。
    final groups = <PresentationGroup, List<DiagnosisSyndromeCard>>{
      for (final g in PresentationGroup.values) g: [],
    };
    for (final s in widget.syndromes) {
      final g =
          presentationGroupOf(s.syndromeId) ?? PresentationGroup.description;
      groups[g]!.add(s);
    }

    final children = <Widget>[];
    // 展示顺序：逻辑 → 剧情 → 角色 → 描写（逻辑链最该先修，描写最轻）
    const order = [
      PresentationGroup.logic,
      PresentationGroup.plot,
      PresentationGroup.character,
      PresentationGroup.description,
    ];
    for (var i = 0; i < order.length; i++) {
      final items = groups[order[i]]!;
      if (items.isEmpty) continue;
      if (children.isNotEmpty) {
        children.add(SyndromeSectionDivider(label: order[i].label));
      }
      _appendBlocks(children, items);
    }

    return Column(children: children);
  }

  Widget _buildSyndromeBlock(DiagnosisSyndromeCard s) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SyndromeBlock(
        syndrome: s,
        tracked: _trends[s.syndromeId],
        // ADR-C132 批3（anchor_ack）：确认指认交互下传（无诊断上下文
        // 时 onAcknowledge = null，证据块不渲染确认入口）。
        acknowledgedEvidence: _acknowledgedEvidence,
        onAcknowledgeEvidence:
            (widget.sessionId != null && _chapterId.isNotEmpty)
            ? _acknowledgeEvidence
            : null,
      ),
      if (widget.sessionId != null) ...[
        const SizedBox(height: 8),
        SyndromeConfirmationBar(syndrome: s, sessionId: widget.sessionId!),
      ],
      // ADR-C133 批2（M2）：复述根因入口。仅在有诊断上下文（sessionId +
      // chapterId）且该症候有「为什么」根因解释时渲染——无解释不编造根因。
      if (widget.sessionId != null &&
          _chapterId.isNotEmpty &&
          (s.explanation?.trim().isNotEmpty ?? false)) ...[
        const SizedBox(height: 8),
        M2RecallBar(
          syndromeId: s.syndromeId,
          syndromeName: s.name,
          rootCauseText: s.explanation!.trim(),
          sessionId: widget.sessionId!,
          chapterId: _chapterId,
          messageId: widget.messageId,
        ),
      ],
      // T-20261119-01：学员主动「就这条开练」入口（对齐 web syn-practice）。
      // 与教练主动推荐的 TeacherSuggestionCard 并行；不走 chat_gates 四道闸。
      // 无 sessionId 时不渲染（训练结果须挂会话，无会话则无处落库）。
      if (widget.sessionId != null) ...[
        SynPracticeBar(syndromeId: s.syndromeId, syndromeName: s.name),
      ],
    ],
  );

  void _appendBlocks(List<Widget> out, List<DiagnosisSyndromeCard> items) {
    for (var i = 0; i < items.length; i++) {
      out.add(_buildSyndromeBlock(items[i]));
      if (i < items.length - 1) out.add(const SizedBox(height: 12));
    }
  }
}
