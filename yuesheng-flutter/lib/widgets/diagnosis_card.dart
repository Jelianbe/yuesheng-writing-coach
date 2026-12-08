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
import '../config/app_theme.dart';
import '../config/diagnosis_style.dart';
import '../config/teaching_labels.dart';
import 'thinking_chain.dart';
import 'yue_sheet.dart';
import '../data/repositories/app_state_repository.dart';
import '../data/repositories/diagnosis_repository.dart';
import '../data/repositories/edit_diff_event_repository.dart';
import '../data/repositories/session_repository.dart';
import '../services/decode_guard.dart';
import '../services/discovery_card_payload.dart';
import '../providers/app_providers.dart';
import '../providers/chat_store.dart';
import '../providers/session_providers.dart';
import '../services/message_card_service.dart';
import '../services/student_profile_compute.dart';
import '../services/syndrome_registry.dart';
import '../services/syndrome_tracker.dart';
import '../services/teaching_state_cache.dart';
import '../types/teaching_types.dart';
import 'syndrome_detail_modal.dart';
import 'diagnosis_card_parts.dart';
import 'excluded_folded_section.dart';
import 'discovery_folded_section.dart';
import 'm2_recall_bar.dart';
import '../theme/app_typography.dart';
import '../config/app_palette.dart';
import '../config/svc_copy.dart';
import '../services/interaction_event_service.dart'
    show InteractionEventService;

/// 严重度 → 矿物色 + 文字色
class _SeverityConfig {
  final Color bgColor;
  final Color textColor;
  const _SeverityConfig(this.bgColor, this.textColor);
}

/// 严重度 → 配色（委托唯一真源 `config/diagnosis_style.dart`：
/// 详情面板与症候卡共用一套矿物色，未知 key 回退 L1 语义不变）。
_SeverityConfig _severityConfigFor(AppPalette p, String s) {
  final accent = severityAccent(p, s);
  return _SeverityConfig(accent.bg, accent.accent);
}

/// 教学状态 → 色点颜色（批次 45：对齐 RN SyndromeTag P0-3，
/// 教学状态存在时色点优先显示教学状态色，否则回退严重度色）
Color _teachingStateDotColor(BuildContext context, TeachingState state) =>
    switch (state) {
      TeachingState.identified => context.palette.warning, // 刚识别 → 警告色
      TeachingState.inProgress => context.palette.primaryDeep, // 训练中 → 信息竹青
      TeachingState.consolidating => context.palette.primary, // 趋稳中 → 成功竹青
      TeachingState.mastered => context.palette.disabledText, // 已掌握 → 禁用灰
    };

/// 卡片默认文案（不用 record 类型：字段访问不能出现在 const 表达式中）
class _CardText {
  static const String headerTitle = '本次诊断';
  static const String problemSuffix = ' 个问题';
  static const String evidenceLabel = '证据：';

  /// 症候教学解释行标签（批次 N10）。
  static const String whyLabel = '为什么：';
  static const String rewriteTitle = '改写建议';
  static const String emptyHint = '本次未发现显著问题';
  static const String noEvidence = '（无证据列表）';

  // ── W-49 / T-20261105-03：诊断话语标签 ──
  // 三条口径（不可违反）：① 与 whyLabel / evidenceLabel / 「归因」两两不同，否则学员分不清语义；
  // ② 不得硬编码在 widget 里；③ 皆有对应断言（C5：两两 isNot）。
  static const String readerImpactLabel = '预计效果：';
  static const String rootCauseLabel = '根因';
  static const String feedbackSummaryLabel = '本轮小结';

  // ── T-20261021-01：干预价值徽标 + 形态行标签 ──
  // 同族口径：与上述标签及「暂时无法判断」徽标两两不同（C5 断言）。
  static const String formLabel = '形态：';

  /// T-20261105-03：下一步重点行标签（与上述标签两两不同，C5 断言同族）。
  static const String nextFocusLabel = '下一步重点：';
  static const String roleLabel = '作用：'; // T-20261110-12：R5 裁前缀型 · C5 同族断言
  const _CardText._();
}

/// T-20261021-01：干预价值档位 → 徽标文案（卡片侧映射）。
///
/// high=值得练 / medium=可练；**low 与 null 不渲染**（low = 无信息量，
/// 渲染反而稀释诊断信号）。语义 ≠ severity：severity 答「问题多严重」，
/// iv 答「练了有没有用」（`intervention_value.dart` 头注）⇒ 徽标色系与
/// severity 矿物色分开（C7：不同色系），形态复用 [_buildTeachingStateBadge]
/// 同款视觉参数。
const Map<String, String> _kIvLabels = {'high': '值得练', 'medium': '可练'};

/// T-20261021-01：形态结构标记 → 中文名（卡片侧映射，卡 §三规则 3）。
///
/// 英文真源在 `teaching_types.dart` 的 `kFormStructures` /
/// `normalizeFormStructure`（DB CHECK 约束与归一化口径）——**不动真源**，
/// 只在此加展示层中文名 ⇒ 零 R-027。
const Map<String, String> _kFormStructureLabels = {
  'expository': '论文式',
  'interruption': '打断',
  'narrative': '叙事流内',
};

/// 预计效果行标签公开真源：详情面板等外部 widget 复用，避免字面量双写漂移。
const String kReaderImpactLabel = _CardText.readerImpactLabel;

/// 判据标签（设计稿 §4.2「[违背意图][显著]」）公开真源。
///
/// 2026-12-08 补：DTO 缺这两个字段时条目只剩档位，读者看不到"为什么进这一档"。
const String kTagIntentAgainst = '违背意图';
const String kTagVisibilityPronounced = '显著';

/// 根因 / 本轮小结 / 下一步重点标签公开真源（同上：外部 widget 复用，禁止新写字面量）。
const String kRootCauseLabel = _CardText.rootCauseLabel;
const String kFeedbackSummaryLabel = _CardText.feedbackSummaryLabel;
const String kNextFocusLabel = _CardText.nextFocusLabel;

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

  _SeverityConfig _sev(String s) => _severityConfigFor(context.palette, s);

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
        _buildHeader(),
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
        _buildNotOverallHint(),
        // ADR-0006：整体判定区（结构完整度诊断，非文学打分），置 P1-7 上方：
        // 该提示的「总评」指逐条症候清单，本区是结构画像结论，语义不矛盾。
        _buildOverallSection(),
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
            _buildReasoningSection(),
            const SizedBox(height: 12),
            _buildLogicChainHint(),
            _buildSyndromesDetail(),
            // W-22 G1/G3：候选焦点区（位置口径见 _focusCandidatesSlots）。
            ..._focusCandidatesSlots(),
            if (widget.suggestedActions.isNotEmpty) ...[
              const SizedBox(height: 16),
              _buildRewriteBlock(),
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
      if (_nextFocusLine != null) ...[
        const SizedBox(height: 12),
        Text(_nextFocusLine!, style: context.text.caption),
      ],
      if (_feedbackSummaryText != null) ...[
        const SizedBox(height: 12),
        _buildFeedbackSummaryBlock(),
      ],
      // 读者层弱提示：题材/受众/可读性超出文本诊断范围，恒显在详情末尾。
      _buildReaderLayerHint(),
    ];
  }

  // ── 诊断依据区（批次 C：ConfidenceBar + ThinkingChain 竹青化接入）──
  /// 展开详情顶部：归因（焦点理由）+ 诊断信心置信条 + 诊断依据步骤链（默认折叠）。
  ///
  /// 批次 N10：`focus_reason` 原埋在「卡片展开 + 诊断依据链展开」两重折叠内，走查实测需 **2 次点击**
  /// 才可见（`.ai/reports/2026-09-18-N10-走查.md` §2.8）。现提到展开区首行直接渲染 ⇒ 折叠层数归零（展开卡片即见）。
  Widget _buildReasoningSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_focusReasonText != null) ...[
          _buildFocusReasonBlock(),
          const SizedBox(height: AppSpacing.md),
        ],
        // W-49：根因（整轮问题的成因）。与上方「归因」（为什么选这个焦点）
        // 及症候级「为什么：」（单症候为何被判定）**三者语义不同、并存不覆盖**。
        if (_rootCauseText != null) ...[
          _buildRootCauseBlock(),
          const SizedBox(height: AppSpacing.md),
        ],
        ThinkingChain(title: '诊断依据', steps: _buildDiagnosisSteps()),
      ],
    );
  }

  /// W-49：根因块（轮次级）。样式与 [_buildFocusReasonBlock] 同源但**标签不同**，免学员把「整轮成因」误读成「焦点选择理由」。
  Widget _buildRootCauseBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _CardText.rootCauseLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(_rootCauseText!, style: context.text.caption),
      ],
    );
  }

  /// W-49：根因展示文本（null = 不渲染）。200 字截断，理由同 [_focusReasonText]（R-009 不改写原话）。
  String? get _rootCauseText {
    final raw = widget.rootCauseAnalysis?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 200 ? raw : '${raw.substring(0, 200)}…';
  }

  /// 归因块：本轮教学焦点理由（`teaching_plan.focus_reason`）。语义 = 「为什么**选这个 focus**」
  /// （教学焦点的**选择**理由，非「该症候为何被判定存在」——后者由每症候 `explanation` 承担），
  /// 故独立于「诊断依据」链渲染、不充当链首步（原挂法属语义借用，见走查报告 §2.5）；文案沿用「归因」。
  Widget _buildFocusReasonBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '归因',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(_focusReasonText!, style: context.text.caption),
      ],
    );
  }

  /// focus_reason 的展示文本（null = 不渲染归因步骤）。长度上限 160 字：该字段由 AI 自由生成，
  /// 实测偶有长段落、会撑爆一行 ⇒ 截断而非改写（保留前 160 字加省略号，不做摘要；R-009 不改写原话）。
  String? get _focusReasonText {
    final raw = widget.focusReason?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 160 ? raw : '${raw.substring(0, 160)}…';
  }

  /// W-49：本轮小结块（轮次级反馈总结）。null / 空串 ⇒ 调用方不插入本块（[_feedbackSummaryText] 已做空态归一）。
  Widget _buildFeedbackSummaryBlock() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _CardText.feedbackSummaryLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        Text(_feedbackSummaryText!, style: context.text.caption),
      ],
    );
  }

  /// W-49：本轮小结展示文本（null = 不渲染）。200 字截断，截断而非改写（R-009）。
  String? get _feedbackSummaryText {
    final raw = widget.feedbackSummary?.trim();
    if (raw == null || raw.isEmpty) return null;
    return raw.length <= 200 ? raw : '${raw.substring(0, 200)}…';
  }

  /// T-20261105-03：下一步重点展示行（null = 不渲染）。截断口径同 [_focusReasonText]。
  String? get _nextFocusLine {
    final raw = widget.nextFocus?.trim();
    if (raw == null || raw.isEmpty) return null;
    final text = raw.length <= 160 ? raw : '${raw.substring(0, 160)}…';
    return '${_CardText.nextFocusLabel}$text';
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

  /// 依据链主干 4 步（全部派生自 payload 既有字段，R-019 拆出）。
  List<ThinkingStep> _buildDiagnosisSteps() {
    final syndromes = widget.syndromes;
    final totalEvidence = syndromes.fold<int>(
      0,
      (sum, s) => sum + s.evidenceCount,
    );
    final names = syndromes.map((s) => s.name).join('、');
    final severitySummary = syndromes
        .map((s) => '${s.name}（${severityLabel(s.severity)}）')
        .join('；');
    return [
      ThinkingStep(label: '文本分析', detail: '扫描文本，定位 $totalEvidence 处问题片段'),
      ThinkingStep(
        label: '症候匹配',
        detail: syndromes.isEmpty ? '未匹配到已知症候' : '匹配 $names',
      ),
      ThinkingStep(
        label: '各问题相对轻重',
        detail: severitySummary.isEmpty ? '—' : severitySummary,
      ),
      ThinkingStep(
        label: '建议生成',
        detail: '生成 ${widget.suggestedActions.length} 条改写建议',
      ),
    ];
  }

  // 严重度中文标签真源：config/teaching_labels.dart（原私有 _severityLabel 删除）。
  // ── Header：本次诊断 · N 个问题 · N% 信心 · 展开/收起 ▾ ──
  Widget _buildHeader() {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _toggleExpanded,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.analytics_outlined,
                size: 18,
                color: context.palette.textPrimary,
              ),
              const SizedBox(width: 8),
              Text(
                _CardText.headerTitle,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: context.palette.textPrimary,
                ),
              ),
              const Spacer(),
              _buildHeaderMeta(),
            ],
          ),
        ),
      ),
    );
  }

  /// Header 尾部：问题数 · 信心 · 展开箭头（R-019 清偿拆出）。
  Widget _buildHeaderMeta() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${widget.syndromeCount}${_CardText.problemSuffix}',
          style: context.text.subBody,
        ),
        const SizedBox(width: 8),
        RotationTransition(
          turns: Tween(begin: 0.0, end: 0.5).animate(
            CurvedAnimation(parent: _expandAnim, curve: Curves.easeOut),
          ),
          child: Icon(
            Icons.keyboard_arrow_down,
            size: 20,
            color: context.palette.textTertiary,
          ),
        ),
      ],
    );
  }

  /// P1-7：常驻弱提示——「逐条问题点，不是整篇总评」。
  Widget _buildNotOverallHint() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 4, AppSpacing.lg, 0),
      child: Text(
        '以下是逐条问题点，不是对整篇的总评',
        style: context.text.caption.copyWith(
          color: context.palette.textTertiary,
          fontSize: 11,
        ),
      ),
    );
  }

  // ── ADR-0006：整体判定区（结构完整度诊断，非文学打分）──
  /// 呈现规则（C-4）：
  /// - verdict 三档 + 覆盖度标注（H-3 缺 coverage 不渲染——widget.overall
  ///   为 null 时整体跳过）；
  /// - **无任何数字分数**（R-009 用户主权：「好不好」的最终判断权在学员）；
  /// - 尾部诚实边界句：文笔/情绪感染/意象留存等维度不在系统覆盖内
  ///   （尺子转换方案 C 档豁免），防「系统看起来什么都能评」的信任透支。
  Widget _buildOverallSection() {
    final overall = widget.overall;
    if (overall == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 8, AppSpacing.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildOverallHeaderRow(overall),
          const SizedBox(height: 2),
          Text(
            overall.verdict,
            style: context.text.title.copyWith(fontWeight: FontWeight.w600),
          ),
          ...overall.reasons.map(_buildOverallReasonLine),
          if (overall.keep != null && overall.keep!.isNotEmpty)
            _buildOverallLine('最值得保持：${overall.keep}'),
          if (overall.priority.isNotEmpty)
            _buildOverallLine('建议先改：${overall.priority.join(' → ')}'),
          const SizedBox(height: 4),
          Text(
            '以上是结构层面的判断。文笔质感、情绪感染力、主题立意这些维度不在系统覆盖内，靠你自己或真人教练。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  /// 整体判定标题行：标题 + 覆盖度标注（H-1 的呈现侧对应——局部结论必须显式）。
  Widget _buildOverallHeaderRow(OverallDiagnosis overall) {
    return Row(
      children: [
        Text(
          '整体判定',
          style: context.text.caption.copyWith(
            color: context.palette.textTertiary,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          overall.coverage,
          style: context.text.caption.copyWith(
            color: context.palette.textTertiary,
            fontSize: 11,
          ),
        ),
      ],
    );
  }

  Widget _buildOverallReasonLine(String reason) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 2),
    child: Text(
      '· $reason',
      style: context.text.caption.copyWith(
        color: context.palette.textSecondary,
        fontSize: 11,
        height: 1.4,
      ),
    ),
  );

  Widget _buildOverallLine(String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Text(
      text,
      style: context.text.caption.copyWith(
        color: context.palette.textSecondary,
        fontSize: 11,
      ),
    ),
  );

  // ── 逻辑链同源提示（ADR-C146 步 3/B3）：卡级、数据驱动、零模型参与 ──
  /// 当本轮诊断命中 ≥2 条「逻辑链」症候（P007/P016/P017/P036）时，提示这些
  /// 问题可能同源（事件逻辑没立住）。这是**归因提示，不是合并**——各条仍单独
  /// 成条展示，本提示只点出「它们可能指向同一个根因」。
  ///
  /// 为什么不判「同一段」：evidence 无段号/偏移信息（`DiagnosisSyndromeCard.
  /// evidence` 是纯字符串列表），「同一段」无法可靠判定；故降级为「卡级」
  /// 提示（本轮含多条逻辑链症候即提示），用可靠性换掉段级精度。见 ADR-C146 §4。
  Widget _buildLogicChainHint() {
    final logicHits = widget.syndromes
        .where((s) => kLogicChainSyndromeIds.contains(s.syndromeId))
        .toList();
    if (logicHits.length < 2) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '这几条问题可能同源',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '以下 ${logicHits.length} 条（${logicHits.map((s) => s.name).join('、')}）'
            '往往指向同一个根因：这一段的事件逻辑没立住。先补逻辑，再逐条修。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // ── 读者层弱提示：题材选择/受众匹配/可读性不在文本诊断覆盖内 ──
  /// 视觉刻意做弱（灰字、小一号、Divider 隔开），不与正常症候条目抢注意力。
  Widget _buildReaderLayerHint() {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: context.palette.border),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '读者层 · 需自行判断',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '以上是文本层面的问题。题材选择、受众匹配、读者会不会想读下去——这部分我覆盖不了，请自行判断。',
            style: context.text.caption.copyWith(
              color: context.palette.textTertiary,
              fontSize: 11,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  // ── 标签行：症候名 + 矿物色严重度 chip ──
  Widget _buildTagRow() {
    if (widget.syndromes.isEmpty) {
      return _buildEmptyTagHint();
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

  /// 空症候提示 chip（R-019 清偿拆出）。
  Widget _buildEmptyTagHint() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        0,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: context.palette.l1,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
            child: Text(
              _CardText.emptyHint,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: context.palette.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 单个症候 chip：色点 + 名 + 严重度（R-019 清偿拆出）。
  Widget _buildSyndromeChip(DiagnosisSyndromeCard s) {
    final cfg = _sev(s.severity);
    // 批次 45：教学状态存在时色点优先显示教学状态色（对齐 RN SyndromeTag P0-3）
    final teachingState = _teachingStates[s.syndromeId];
    final dotColor = teachingState != null
        ? _teachingStateDotColor(context, teachingState)
        : cfg.textColor;
    return InkWell(
      // sessionId 非空时可点击打开症候详情弹层（对齐 RN SyndromeTag onPress）
      onTap: widget.sessionId != null ? () => _openSyndromeDetail(s) : null,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        decoration: BoxDecoration(
          color: cfg.bgColor,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: _buildChipLabel(cfg, dotColor, s, teachingState),
      ),
    );
  }

  /// chip 内容：色点 + 症候名 + 严重度 + 干预价值徽标 + 教学状态标注
  /// + 跨块因果缺口徽标 + 第 N 次出现角标。
  /// E-9：教学状态非 identified 时标注「训练中/趋稳中/已掌握」，
  /// 显式提示该症候已有对应训练介入（与训练建议卡互引）。
  Widget _buildChipLabel(
    _SeverityConfig cfg,
    Color dotColor,
    DiagnosisSyndromeCard s,
    TeachingState? teachingState,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          margin: const EdgeInsets.only(right: AppSpacing.xs),
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        Text(
          s.name,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: cfg.textColor,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          severityLabel(s.severity),
          style: TextStyle(
            fontSize: 11,
            color: cfg.textColor.withValues(alpha: 0.85),
          ),
        ),
        // T-20261021-01：干预价值徽标——severity 标签之后（卡 §三落点）。
        // high=值得练 / medium=可练；low 与 null 不渲染。
        ..._buildIvBadgeIfAny(s),
        ..._buildChipTrailingBadges(
          teachingState: teachingState,
          dotColor: dotColor,
          severityTextColor: cfg.textColor,
          s: s,
        ),
      ],
    );
  }

  /// chip 尾部徽标槽位（R-019 清偿：T-20261021-01 插入 iv 徽标后
  /// [_buildChipLabel] 会超 50 行阈值，故把尾部徽标族 spread 化；
  /// 顺序口径不变）。
  ///
  /// 顺序：教学状态 → 跨块因果缺口 → 第 N 次出现 → 作用维（T-20261110-12）。
  List<Widget> _buildChipTrailingBadges({
    required TeachingState? teachingState,
    required Color dotColor,
    required Color severityTextColor,
    required DiagnosisSyndromeCard s,
  }) {
    // 教学状态标签真源：config/teaching_labels.dart。E-9：仅已介入训练的
    // 状态才标注（teachingState 为 null/identified 时 chip 不标注）。
    final stateLabel = switch (teachingState) {
      null || TeachingState.identified => null,
      final s => kTeachingStateLabels[s],
    };
    final occurrence = _trends[s.syndromeId]?.occurrenceCount ?? 0;
    final role = roleOf(s.syndromeId); // T-20261110-12：返 null ⇒ 不渲染（04 空态口径）
    return [
      if (stateLabel != null) ...[
        const SizedBox(width: 4),
        _buildTeachingStateBadge(stateLabel, dotColor),
      ],
      ..._buildPendingBadgeIfAny(s, dotColor),
      if (occurrence >= 2) ...[
        const SizedBox(width: 4),
        _buildOccurrenceBadge(occurrence, severityTextColor),
      ],
      if (role != null) ...[
        const SizedBox(width: 4),
        _buildTeachingStateBadge(
          '${_CardText.roleLabel}$role',
          severityTextColor,
        ),
      ],
    ];
  }

  /// T-20261021-01：干预价值徽标（high=值得练 / medium=可练）。
  ///
  /// low 与 null **不渲染**（low = 无信息量，渲染反而稀释诊断信号）。
  /// 色系与 severity 矿物色分开（C7：不同色系、不得同形）；徽标形态复用
  /// [_buildTeachingStateBadge] 同款视觉参数（10px/w600/12% alpha 底）。
  List<Widget> _buildIvBadgeIfAny(DiagnosisSyndromeCard s) {
    final label = _kIvLabels[s.interventionValue];
    if (label == null) return const [];
    return [
      const SizedBox(width: 4),
      _buildTeachingStateBadge(label, context.palette.success),
    ];
  }

  /// W-15-B：跨块因果缺口徽标——该条结论「暂时无法判断」（依赖分片外
  /// 信息）。复用既有徽标形态（同色系，不新造视觉语言）；非 pending 返空。
  List<Widget> _buildPendingBadgeIfAny(
    DiagnosisSyndromeCard s,
    Color dotColor,
  ) => s.pendingContext == true
      ? [const SizedBox(width: 4), _buildTeachingStateBadge('暂时无法判断', dotColor)]
      : const [];

  /// E-9：教学状态小徽标（训练中/趋稳中/已掌握）
  Widget _buildTeachingStateBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  /// 第 N 次出现角标（仅 N ≥ 2 时调用）
  Widget _buildOccurrenceBadge(int occurrence, Color color) {
    return Text(
      '×$occurrence',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: color.withValues(alpha: 0.9),
      ),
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
        child: Text(_CardText.emptyHint, style: context.text.subBody),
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
      _SyndromeBlock(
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
        _SyndromeConfirmationBar(syndrome: s, sessionId: widget.sessionId!),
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

  // ── 改写建议块：品牌竹青 #E8F0EE 底 + 左竹青 #2D5A52 条 ──
  Widget _buildRewriteBlock() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        decoration: BoxDecoration(color: context.palette.l1),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _CardText.rewriteTitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: context.palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < widget.suggestedActions.length; i++)
                      _buildRewriteAction(i),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 单条改写建议行（序号 + 文本；R-019 清偿拆出）。
  Widget _buildRewriteAction(int index) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: index == widget.suggestedActions.length - 1 ? 0 : AppSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${index + 1}.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.primary,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              widget.suggestedActions[index],
              style: TextStyle(
                fontSize: 13,
                color: context.palette.textDeep,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── 症候详情块内部组件 ──
class _SyndromeBlock extends StatefulWidget {
  final DiagnosisSyndromeCard syndrome;

  /// 跨轮次追踪（可能为 null：新症候无历史/加载失败时不显示趋势行）
  final SyndromeTracked? tracked;

  /// ADR-C132 批3（anchor_ack）：已确认指认的证据集合 + 确认回调
  ///（null = 无诊断上下文，不渲染确认入口）。
  final Set<String> acknowledgedEvidence;
  final ValueChanged<String>? onAcknowledgeEvidence;

  const _SyndromeBlock({
    required this.syndrome,
    this.tracked,
    this.acknowledgedEvidence = const {},
    this.onAcknowledgeEvidence,
  });

  @override
  State<_SyndromeBlock> createState() => _SyndromeBlockState();
}

class _SyndromeBlockState extends State<_SyndromeBlock> {
  /// 证据原文展开状态（点击「展开证据」切换）。
  bool _evidenceExpanded = false;

  @override
  Widget build(BuildContext context) {
    final cfg = _severityConfigFor(context.palette, widget.syndrome.severity);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 左侧严重度色条
        Container(
          width: 4,
          height: 44,
          decoration: BoxDecoration(
            color: cfg.bgColor,
            borderRadius: BorderRadius.circular(AppRadius.xs),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildNameChip(cfg),
              const SizedBox(height: 8),
              _buildWhyRow(),
              // T-20261021-01：形态行（症候级）。置于「为什么」之后、
              // 「对读者」之前——先讲为何判定，再讲它成什么形态，
              // 最后讲读者体验（卡 §三落点）。
              _buildFormRow(),
              // W-49：对读者的影响（症候级）。紧跟「为什么 / 形态」——
              // 先讲问题为何成立、成什么形态，
              // 再讲它让读者体验到什么，最后给证据原文。
              _buildReaderImpactRow(),
              _buildTrendRow(),
              const SizedBox(height: 4),
              _buildEvidenceRow(),
            ],
          ),
        ),
      ],
    );
  }

  /// 症候名小 chip（R-019 清偿：批次 N10 由 build 拆出，为「为什么」行腾额）。
  /// 若该症候有「量」维度标签（诊断维度改进方案 §2.1），在名后追加小徽章。
  Widget _buildNameChip(_SeverityConfig cfg) {
    final qty = quantityTagOf(widget.syndrome.syndromeId);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: cfg.bgColor,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Text(
            widget.syndrome.name,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cfg.textColor,
            ),
          ),
        ),
        if (qty != null) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: 1,
            ),
            decoration: BoxDecoration(
              border: Border.all(color: cfg.textColor.withValues(alpha: 0.4)),
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
            child: Text(
              qty.label,
              style: TextStyle(
                fontSize: 10,
                color: cfg.textColor.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 教学解释行（批次 N10）：`syndromes[].explanation` —— 该症候
  /// **为什么被判定存在**（AI 定义为「问题描述 + 判断理由」）。
  ///
  /// 该字段此前从未进入卡片 payload，故恒不渲染；接线后**默认展示、不需额外点击**，
  /// 与同块内「证据」行（指出位置）共同构成用户诉求的「指出位置 + 为什么」。
  /// null / 空串时不渲染（数据诚实：不编造理由）。
  ///
  /// 视觉提档（批次 N11，2026-09-18）：原与「证据」正文**同级同色**
  /// （`caption` = 12px + textSecondary）⇒ 独立验证判断「长卡片里易被当作
  /// 辅助说明略过，有重演『接出来了但用户仍不看』的风险」。
  /// 现提为 13px + `textDeep`（深青）+ `height: 1.5`，成为症候块内的**视觉次强项**
  /// （仅弱于严重度 chip），且 13px 与本卡片既有次级档一致
  /// （header meta / 改写建议 / 本文件 1087 行的 13px textDeep 散文行）。
  Widget _buildWhyRow() {
    final why = widget.syndrome.explanation?.trim();
    if (why == null || why.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _CardText.whyLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            why,
            style: context.text.subBody.copyWith(
              color: context.palette.textDeep,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// T-20261021-01：形态行（症候级）——成段事实条数 + 结构标记。
  ///
  /// 两字段**均非空**才渲染：形态是双要素（组合⑤），缺一即无形态证据
  /// （数据诚实：不编造）。位置口径（卡 §三）：「为什么」之后、
  /// 「对读者」之前——先讲为何判定，再讲它成什么形态，最后讲读者体验。
  ///
  /// 中文映射见 [_kFormStructureLabels]（卡片侧常量）：英文真源
  /// （`kFormStructures` / `normalizeFormStructure`）与 DB CHECK 约束不动
  /// ⇒ 零 R-027。两字段是**结构化数据**（int + 枚举），不是 AI 的话
  /// ⇒ 可渲染为结构化标签，不适用 R-009「不替用户改写」。
  Widget _buildFormRow() {
    final count = widget.syndrome.formFactCount;
    final structure = widget.syndrome.formStructure;
    if (count == null || structure == null) return const SizedBox.shrink();
    final structureLabel = _kFormStructureLabels[structure];
    // 兜底：越界枚举（理论上游已归一，此处防直接构造的未归一 DTO）
    // ⇒ 不渲染、不抛、不编造。
    if (structureLabel == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _CardText.formLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(width: 4),
          // Flexible：长结构名 + 大计数在窄屏可换行，不溢出。
          Flexible(
            child: Text(
              '$structureLabel · $count 条成段事实',
              style: context.text.subBody.copyWith(
                color: context.palette.textDeep,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// W-49：该症候「对读者的影响」行。空 ⇒ [SizedBox.shrink]（不占位、不编造）。
  ///
  /// 80 字截断（比轮次级 200 更紧）：症候块里经常有 3–5 条，逐条长段落会把
  /// 卡片撑高到需要滚动才能看完一轮诊断。截断而非改写（R-009）。
  Widget _buildReaderImpactRow() {
    final impact = widget.syndrome.readerImpact?.trim();
    if (impact == null || impact.isEmpty) return const SizedBox.shrink();
    final text = impact.length <= 80 ? impact : '${impact.substring(0, 80)}…';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _CardText.readerImpactLabel,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.palette.textDeep,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: context.text.subBody.copyWith(
              color: context.palette.textDeep,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// 趋势行：仅 improving/worsening 显示（stable 不制造噪音；
  /// 诚实派生自跨轮次严重度差分，无数据时不显示）。
  Widget _buildTrendRow() {
    final tracked = widget.tracked;
    if (tracked == null) return const SizedBox.shrink();
    final (icon, text, color) = switch (tracked.trend) {
      'improving' => ('↗', '较上次诊断好转', context.palette.primary),
      'worsening' => ('↘', '较上次诊断加重', context.palette.danger),
      _ => (null, null, null),
    };
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            icon!,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(width: 3),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// 证据行：无证据 / 有原文可展开 / 仅计数（旧数据无原文时如实展示）。
  Widget _buildEvidenceRow() {
    final evidence = widget.syndrome.evidence;
    final count = widget.syndrome.evidenceCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 证据
        Text(
          _CardText.evidenceLabel,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.palette.textDeep,
          ),
        ),
        const SizedBox(height: 4),
        if (count == 0)
          Text(_CardText.noEvidence, style: context.text.caption)
        else if (evidence.isNotEmpty)
          _buildEvidenceToggle(evidence, count)
        else
          // 旧版数据仅有计数、无证据原文：不承诺可查看（批次80 M1 教训延续）
          Text(
            '（共 $count 处证据）',
            style: TextStyle(
              fontSize: 12,
              color: context.palette.textDeep,
              fontStyle: FontStyle.italic,
            ),
          ),
        if (_evidenceExpanded && evidence.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final e in evidence)
            _EvidenceQuote(
              text: e,
              // ADR-C132 批3（anchor_ack）：确认指认 = 学员确认教练
              // 指认的片段位置（埋点；无诊断上下文时静默不可用）。
              acknowledged: widget.acknowledgedEvidence.contains(e),
              onAcknowledge: widget.onAcknowledgeEvidence == null
                  ? null
                  : () => widget.onAcknowledgeEvidence!(e),
            ),
          _buildFalseBoundaryHint(),
        ],
      ],
    );
  }

  /// E-5：误判边界提示——manual 已有例外情况条款，本条把人工边界延伸到 UI，
  /// 告诉学员刻意的写作手法可能不适用此条诊断。
  Widget _buildFalseBoundaryHint() {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        '若此处是你刻意的写作手法（如重复表现人物语气），此条可忽略。',
        style: context.text.caption.copyWith(
          color: context.palette.textTertiary,
          fontSize: 11,
          fontStyle: FontStyle.italic,
        ),
      ),
    );
  }

  /// 证据展开/收起开关（有原文时显示可点击入口）。
  Widget _buildEvidenceToggle(List<String> evidence, int count) {
    return GestureDetector(
      onTap: () => setState(() => _evidenceExpanded = !_evidenceExpanded),
      behavior: HitTestBehavior.opaque,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _evidenceExpanded ? '▾ 收起证据（$count 处）' : '▸ 展开证据（$count 处）',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.palette.primary,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.keyboard_arrow_down,
            size: 14,
            color: context.palette.primary,
          ),
        ],
      ),
    );
  }
}

/// 证据原文引用块：左侧竹青色竖线 + 斜体弱色文本。
/// ADR-C132 批3（anchor_ack）：可选「确认指认」动作（学员确认教练
/// 指认的片段 → 埋点；已确认态显示勾选，不重复记录）。
class _EvidenceQuote extends StatelessWidget {
  final String text;
  final bool acknowledged;
  final VoidCallback? onAcknowledge;

  const _EvidenceQuote({
    required this.text,
    this.acknowledged = false,
    this.onAcknowledge,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 16,
            margin: const EdgeInsets.only(top: 2, right: 8),
            decoration: BoxDecoration(
              color: context.palette.primary,
              borderRadius: BorderRadius.circular(AppRadius.xs),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: context.palette.textDeep,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          if (onAcknowledge != null) ...[
            const SizedBox(width: 8),
            _buildAcknowledgeAction(context),
          ],
        ],
      ),
    );
  }

  /// R-019 拆出：「确认指认」动作（未确认态可点；已确认态显示勾选，不重复记录）。
  Widget _buildAcknowledgeAction(BuildContext context) {
    return InkWell(
      onTap: acknowledged ? null : onAcknowledge,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: acknowledged
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle,
                    size: 14,
                    color: context.palette.primary,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '已确认',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.palette.primary,
                    ),
                  ),
                ],
              )
            : Text(
                '确认指认',
                style: TextStyle(fontSize: 11, color: context.palette.primary),
              ),
      ),
    );
  }
}

// ── D5-B：症候确认栏（对齐 RN DiagnosisConfirmationBar）──
//
// 状态机：pending → (confirmed | partial | disputed)
// 点击后调用 DiagnosisService.confirmDiagnosis/disputeDiagnosis 落库，
// 并立即切换本地状态展示（即时反馈）。
class _SyndromeConfirmationBar extends ConsumerStatefulWidget {
  final DiagnosisSyndromeCard syndrome;
  final String sessionId;

  const _SyndromeConfirmationBar({
    required this.syndrome,
    required this.sessionId,
  });

  @override
  ConsumerState<_SyndromeConfirmationBar> createState() =>
      _SyndromeConfirmationBarState();
}

class _SyndromeConfirmationBarState
    extends ConsumerState<_SyndromeConfirmationBar> {
  /// 当前确认状态（本地内存态；落库到 active_problems）
  String _status = 'pending';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _hydrateStatusFromDb();
  }

  /// 交互批 #8：从 active_problems.confirmation_status **回灌裁决态**。
  /// 缺陷本体 = `_status` 硬编码 pending、重建后已裁决的症候会再次提问并允许
  /// 重复裁决；重复质疑累积 `shouldUnlockSyndrome` 的「≥2 质疑」计数 ⇒ 是
  /// 教学状态机的数据污染，不只是 UX。
  /// 已知近似：「部分认同」落库同为 'confirmed'（区分仅存于留痕字段 level）
  /// ⇒ 重进后 partial 显示为「已认同」——比重新提问诚实，登记为边界。
  Future<void> _hydrateStatusFromDb() async {
    try {
      final problems = await DiagnosisRepository(
        ref.read(appDatabaseProvider),
      ).listActiveProblems(widget.sessionId);
      // 查询期间用户已点击 ⇒ 以本次真实操作优先，不回收
      if (!mounted || _status != 'pending') return;
      final dbStatus = problems
          .where((p) => p.syndromeId == widget.syndrome.syndromeId)
          .firstOrNull
          ?.confirmationStatus;
      final mapped = switch (dbStatus) {
        'confirmed' => 'confirmed',
        'rejected' => 'disputed',
        _ => null, // suspected / ignored / 无行 ⇒ 维持 pending，照常提问
      };
      if (mapped != null) setState(() => _status = mapped);
    } catch (e, st) {
      // hydrate 失败 = 退回旧行为（多问一次，不崩不猜）——留痕可追溯
      logSilentDegrade(
        operation: 'hydrateConfirmationStatus',
        error: e,
        stack: st,
      );
    }
  }

  /// 失败反馈单一出口（R-019 真分解：确认/质疑/插入三路降级共用）。
  /// 纪律 = NN/g「点了就要被告知为什么没成」+ 文案必须与「状态未切换、可重试」
  /// 的真实行为一致，不制造「已生效」假象。
  void _showFailureSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _confirm(String level) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final service = ref.read(diagnosisServiceProvider);
    try {
      await service.confirmDiagnosis(
        widget.sessionId,
        widget.syndrome.syndromeId,
        widget.syndrome.name,
        Severity.fromString(widget.syndrome.severity) ?? Severity.l1,
        level: level,
      );
      if (mounted) setState(() => _status = level);
      // B1：部分认同 → 插入 PartialAgreementCard（反馈表单），让学员补充具体差异。
      // 按钮点击后即切到 _buildStatus，仅能触发一次，无需去重。
      if (level == 'partial' && mounted) {
        try {
          await insertPartialAgreementCard(
            SessionRepository(ref.read(appDatabaseProvider)),
            widget.sessionId,
            widget.syndrome.syndromeId,
            widget.syndrome.name,
            widget.syndrome.severity,
          );
          final messages = await SessionRepository(
            ref.read(appDatabaseProvider),
          ).listMessages(widget.sessionId);
          ref.read(chatStoreProvider.notifier).setMessages(messages);
        } catch (e, st) {
          // 部分认同卡片插入失败**不阻断确认主流程**（确认本身已落库成功）——
          // 但必须留痕 + 告知用户降级去向（否则「部分认同」看起来像只生效了一半）。
          logSilentDegrade(
            operation: 'insertPartialAgreementCard',
            error: e,
            stack: st,
          );
          _showFailureSnack('部分认同已记录；反馈卡片暂不可用，可在对话中直接补充差异');
        }
      }
    } catch (e, st) {
      // 落库失败不切换状态（保持 pending，可重试）。R-028：静默降级必须留痕；
      // NN/g《Disabled/失败》判据：用户点了就要告诉他为什么没成——否则与「死按钮」不可分。
      logSilentDegrade(operation: 'confirmDiagnosis', error: e, stack: st);
      _showFailureSnack(kOperationFailed('确认'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// 质疑前置（2026-09-29 反馈修复）：必须先说明"哪里不对"再提交异议。
  /// 裸"有异议"一键即拒会被想逃训练的学员滥用，绕开结构层诊断；
  /// 要求补充信息能逼出具体判断，也留痕。
  Future<void> _dispute() async {
    if (_submitting) return;
    final reason = await _showDisputeReasonDialog();
    if (reason == null || reason.trim().isEmpty) return; // 取消或不填 ⇒ 不提交
    // P0-3：最小长度校验——「不对」二字即过等于没填，逼不出具体判断也无留痕价值。
    if (reason.trim().length < 5) {
      _showFailureSnack('请写具体一些（至少 5 个字），说明哪里不对');
      return;
    }
    await _commitDispute(reason.trim());
  }

  Future<String?> _showDisputeReasonDialog() {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('提交异议'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '说明你觉得哪里不对（具体到哪一句 / 哪个判断）',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('提交异议'),
          ),
        ],
      ),
    );
  }

  Future<void> _commitDispute(String reason) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final service = ref.read(diagnosisServiceProvider);
    try {
      await service.disputeDiagnosis(
        widget.sessionId,
        widget.syndrome.syndromeId,
        widget.syndrome.name,
        reason: reason,
      );
      if (mounted) setState(() => _status = 'disputed');
    } catch (e, st) {
      // 质疑落库失败保持 pending（可重试）——留痕 + 用户可见失败反馈（同确认栏判据）。
      logSilentDegrade(operation: 'disputeDiagnosis', error: e, stack: st);
      _showFailureSnack(kOperationFailed('提交异议'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// P1-1：二次确认弹窗——明示永久静音语义 + 恢复路径（成长页）。
  /// 此前是零理由一键暗门，现加确认；定位为「类型声明」操作，不需要理由。
  Future<bool> _confirmDismissForever() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('永久静音此问题？'),
        content: const Text(
          '将不再主动报这个问题（跨会话生效）。\n'
          '这是你的写作类型声明，不需要写理由。\n'
          '以后想恢复，可在「成长」页重新开启。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('以后都别报'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// 诊断编辑器：「不适用，以后别报」——把症候 ID 写入全局 disabledIds，
  /// 同时把当前这条标 disputed。用户不是惩罚症候，是声明自己的写作类型。
  Future<void> _dismissForever() async {
    if (_submitting) return;
    final confirmed = await _confirmDismissForever();
    if (!confirmed) return;
    setState(() => _submitting = true);
    try {
      final repo = AppStateRepository(ref.read(appDatabaseProvider));
      final prefs = await repo.getDiagnosisPrefs() ?? DiagnosisPrefs();
      final updated = prefs.copyWith(
        disabledIds: {...prefs.disabledIds, widget.syndrome.syndromeId},
      );
      await repo.setDiagnosisPrefs(updated);
      // 同时把当前这条标 disputed（别留在 active_problems）
      await ref
          .read(diagnosisServiceProvider)
          .disputeDiagnosis(
            widget.sessionId,
            widget.syndrome.syndromeId,
            widget.syndrome.name,
          );
      if (mounted) setState(() => _status = 'dismissed');
    } catch (e, st) {
      logSilentDegrade(
        operation: 'dismissSyndromeForever',
        error: e,
        stack: st,
      );
      _showFailureSnack(kOperationFailed('操作'));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: context.palette.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: _status == 'pending' ? _buildPending() : _buildStatus(),
    );
  }

  /// pending：提问 + 三个操作按钮
  Widget _buildPending() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          kConfirmationBarText['pending']![0],
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: context.palette.textDeep),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildActionButton(
              label: '认同',
              bg: context.palette.primary,
              fg: context.palette.onPrimary,
              onTap: () => _confirm('confirmed'),
            ),
            const SizedBox(width: 8),
            _buildActionButton(
              label: '部分认同',
              bg: context.palette.background,
              fg: context.palette.l2Text,
              border: context.palette.l2,
              onTap: () => _confirm('partial'),
            ),
            const SizedBox(width: 8),
            _buildActionButton(
              label: '不认同',
              bg: context.palette.background,
              fg: context.palette.l3Text,
              border: context.palette.l3,
              onTap: _dispute,
            ),
          ],
        ),
        const SizedBox(height: 4),
        _buildDismissLink(),
      ],
    );
  }

  Widget _buildDismissLink() {
    return TextButton(
      onPressed: _submitting ? null : _dismissForever,
      style: TextButton.styleFrom(
        foregroundColor: context.palette.l3Text,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: const Text('这个问题不适用我，以后别报', style: TextStyle(fontSize: 12)),
    );
  }

  Widget _buildActionButton({
    required String label,
    required Color bg,
    required Color fg,
    Color? border,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: _submitting ? null : onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          side: border != null ? BorderSide(color: border) : null,
          minimumSize: const Size(70, 36),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        child: _submitting && label == '认同'
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.palette.onPrimary,
                ),
              )
            : Text(label),
      ),
    );
  }

  /// 已确认/质疑：状态行 + 提示文案。
  /// 文案真源：config/teaching_labels.dart 的 kConfirmationBarText（治 §4-194）。
  /// ★ disputed（异议）与 dismissed（永久静音/不适用）两态分治：
  ///   disputed 仅「已记录异议」，绝不出现「不适用」；「不适用」语义只归 dismissed。
  (IconData, String, String, Color) _statusDisplay() {
    final icon = switch (_status) {
      'confirmed' => Icons.check_circle_outline,
      'partial' => Icons.change_circle_outlined,
      'disputed' => Icons.cancel_outlined,
      'dismissed' => Icons.do_not_disturb_on_outlined,
      _ => Icons.help_outline,
    };
    final color = switch (_status) {
      'confirmed' => context.palette.primary,
      'partial' => context.palette.l2Text,
      'disputed' => context.palette.l3Text,
      'dismissed' => context.palette.l3Text,
      _ => context.palette.textSecondary,
    };
    final pair = kConfirmationBarText[_status] ?? const ['', ''];
    final statusText = pair.first;
    final hint = pair.length > 1
        ? pair[1].replaceAll('{name}', widget.syndrome.name)
        : '';
    return (icon, statusText, hint, color);
  }

  Widget _buildStatus() {
    final (icon, statusText, hint, color) = _statusDisplay();
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Text(
              statusText,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(hint, textAlign: TextAlign.center, style: context.text.caption),
      ],
    );
  }
}
