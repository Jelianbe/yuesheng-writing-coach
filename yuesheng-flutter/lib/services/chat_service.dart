// ─────────────────────────────────────────────────────────────
// ChatService — 主编排器
// 复刻 yuesheng-android/src/services/chat-service.ts 的 sendMessage 主链路
//
// 简化范围（"先主路核心"原则）：
//   - Editor / Teacher 分支已实现（批次 1-7 补齐，
//     见 chat_gates.dart 触发与持久化）
//   - onTrainingResult 回调已接线（SendMessageCallbacks.onTrainingResult，
//     步骤 11 解析训练结果后触发，UI 侧 WritingCoachPanel/ChatPage 消费）
//
// 已实现主链路：
//   1. addMessage(user) → listMessages
//   2. getTeachingState → subphase + isBeginner
//   3. listActiveProblems
//   4. buildSystemPromptV2 → system message
//   5. focus-resolver + training-evaluator + L3 结构化症候详情
//   6. streamChat + 拦截诊断块
//   7. parseDiagnosis + validateDiagnosisOutput
//   8. addMessage(assistant)
//   9. commitDiagnosisWithHistory + phase-mapper resolver + updatePhase/updateBeginnerLevel
//  10. parseTrainingResult + appendTeachingHistory（FEEDBACK 子阶段）
//  11. onComplete
//
// ★ 步骤归属订正（2026-10-12 D5-B1，外部评审 N6）：步骤 9-11 的**实现已不在
//   本文件**——诊断流编排在 `DiagnosisFlowHandler`（落库序列 / 阶段迁移 /
//   Teacher / GenUI / 训练结果），注入侧判据在 `DiagnosisInjectionService
//   .runDiagnosisFlow`；本文件只保留 `_runDiagnosisFlow` 纯参数转接薄壳
//   （见下方 :765 附近注释）。此处保留编号仅为**链路可读性**，不再是
//   「本类实现」的声明——两份文档同时自称持有 9-11 即为该条评审命中处。
//
// 学员画像注入（批次1-7-3）：
//   - 在 system prompt 之后、引用内容注入之前，插入 buildStudentContext 文本
// ─────────────────────────────────────────────────────────────

// 私有字段（_xxx）+ 公开命名参数（xxx）模式无法用 initializing formal
// ignore_for_file: prefer_initializing_formals

// ADR-C74 K-7：5 个 _inject* 方法 + 11 跟随 helper + _insertPhaseSummaryOnMastered
// 迁至 MessageInjector（lib/services/message_injector.dart），ChatService 改为
// 委派。下游消费者（DiagnosisCommitter K-2..K-5 字段 + MessageInjector 装配参数）
// 仍需 ChatService 持仓储引用作为 DI 中转，故以下字段在 ChatService 内部暂未
// 直接消费但保留（X-041c / 批次66-72 装配契约不变，测试 fixture 兼容）。
// ★ D5-B4（2026-10-12）：原此处有 `// ignore_for_file: unused_field`。
//   实测移除后 `dart analyze lib` 仍 **rc=0 / 0 warning / 0 条 unused_field**
//   ⇒ 该 ignore 掩盖零个字段（外部评审 U4 记的「未知数量」实测为 0），
//   已删除。理由：留着它会**持续掩盖未来新引入的死字段**（评审 §197）。

import 'chat_service_diagnosis_focus.dart';
import 'dart:async';

import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/l2_route_hysteresis.dart';
import 'package:flutter/foundation.dart';
import 'package:writingcoach/config/shared_constants.dart';
import 'package:writingcoach/config/injection_constraints.dart';
import 'package:writingcoach/contracts/reference_capability.dart';
import 'package:writingcoach/services/token_budget_guard.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/app_state_repository.dart';
import 'package:writingcoach/services/diagnosis_tier_bridge.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/chat_context_builder.dart';
import 'package:writingcoach/services/chat_training_parser.dart'
    show kTrainingStart;
import 'package:writingcoach/services/outline_parser.dart';
import 'package:writingcoach/services/fact_parser.dart';
import 'package:writingcoach/services/genui_parser.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_parser.dart';
import 'package:writingcoach/services/discovery_card_payload.dart';
import 'package:writingcoach/services/message_injector.dart';
import 'package:writingcoach/services/llm_client.dart';
import 'package:writingcoach/services/llm_output_guard.dart';
import 'package:writingcoach/services/llm_usage.dart';
import 'package:writingcoach/services/skill_dispatcher.dart';
import 'package:writingcoach/services/stage_drop_notice.dart';
import 'package:writingcoach/services/diagnosis_injection_service.dart';
import 'package:writingcoach/services/injection_segments.dart';
import 'package:writingcoach/services/prompt_assembly_service.dart';
import 'package:writingcoach/services/message_assembly_service.dart';
import 'package:writingcoach/types/teaching_types.dart';

/// 批次64（B62f）诊断请求标记（ADR-C74 K-7 迁至 MessageInjector：
/// lib/services/message_injector.dart._kDiagnosisRequestMarker）

/// ChatService 依赖：所有 Repository + LlmClient
class ChatService {
  final SessionRepository _sessionRepo;
  final TeachingStateRepository _stateRepo;
  final DiagnosisRepository _diagnosisRepo;
  final ReferenceCapability _referenceRepo;
  final LlmClient _llmClient;

  /// X-041c：训练结果持久化仓储（可选——不装配则跳过 training_results 落库）
  /// 真源：PracticeStore.trainingResult 仅存内存态；装配后训练轮反馈命中时
  /// 同步写入 training_results 表，补全 GrowthStore.trainingStats 数据源。
  /// 设计为可选参数：避免破坏 30+ 处现有测试构造（默认 null 跳过回写）。

  /// D1/D2 Phase 2：应用状态仓储（可选——不装配则跳过用户自定义人格注入，
  /// 走系统预设路径，行为零变化。避免破坏 30+ 处现有测试构造，同 trainingResultRepo）。
  final AppStateRepository? _appStateRepo;

  /// 诊断编辑器：用户永久关闭的症候 ID（由 UI 层在诊断开始前从
  /// AppStateRepository 读入后设置；空集 = 全启用，历史行为）。
  Set<String> disabledSyndromeIds = const {};

  // ─── 四大纯能力（选项 B 依赖倒置：经 capability provider 注入，默认 const impl） ───
  // 阶段 1：消费层从顶层纯函数迁移到能力方法；impl 为纯委托，行为零变更。
  // 生产侧经 chatServiceProvider 读 capability provider 注入；测试替身
  // （_FakeChatService）override sendMessage 整体、不触达本字段，默认值无害。
  final TeachingCapability _teaching;

  /// 批次66（B62i）：人物知识仓储（可选——不装配则跳过时序矛盾观察）

  /// 批次67（B62j）：事件知识仓储（可选——不装配则跳过 F07 因果链观察）

  /// 批次67（B62j）：支线知识仓储（可选——不装配则跳过 F11 情节闭环观察）

  /// 批次72（大纲层）：大纲仓储（可选——装配后实体索引注入 + 提取落库才可用）
  /// K-9 起 outlineRepo 由 DiagnosisFlowHandler / MessageInjector 各自持有，
  /// ChatService 不再直接消费；保留构造参数以兼容既有测试 fixture（无副作用）。

  /// （历史注记，2026-10-12 D5-B1 订正）此处原为 `final DiagnosisCommitter?
  /// _diagnosisCommitter` 字段及其 K-1 期文档。该字段已随拆分移除——ChatService
  /// 不再直接持有 DiagnosisCommitter；生产实例由
  /// `session_providers.dart` 的 `diagnosisCommitterProvider` 构造并经
  /// `messageInjectorProvider` / `diagnosisFlowHandlerProvider` 注入。
  /// 保留本注记而非静默删除，是为防「字段曾在此」的旧结论被后续会话复述。

  /// 系统消息注入编排器（ADR-C74 K-7）
  ///
  /// sendMessage 主流程中 5 个 system 消息注入步骤（5.0 学员画像 / 5.1 引用 /
  /// 5.1.x 章节观察 / 5.2 附属文件 / 6 诊断锁）的独立持有者。
  /// ChatService 改为委派，自身不持有注入链逻辑。X-025-ARCH 教训：
  /// 必须是「独立类 + DI」模式，不可用 extension 拆分。
  final MessageInjector _messageInjector;

  /// 诊断流编排器（ADR-C74 K-9）：sendMessage 主流程中诊断链方法（步骤 9-10
  /// 解析 + 持久化 / 步骤 11 提交 + Teacher + GenUI / 步骤 11 FEEDBACK 训练
  /// 结果）的独立持有者；连续失败计数等 helper 随方法迁入。X-025-ARCH 教训：
  /// 必须是「独立类 + DI」模式，不可用 extension 拆分。
  final DiagnosisFlowHandler _diagnosisFlowHandler;

  /// 阶段总结卡 helper 已迁 MessageInjector（ADR-C74 K-7，见 message_injector.dart）。

  /// 公开委派（ADR-C74 K-9）：分块诊断生成的完整 AI 输出（D4-A）。
  ///
  /// 由 ChatDiagnosisController / WritingCoachDiagnosisRunner 调用；实现已迁
  /// DiagnosisFlowHandler，本方法薄壳委派（K-5 同款同名同参同返回）。
  /// S3（R-027 已批）：discovery = 出口三折叠条数据（null ⇒ 不落 key ⇒ S0）。
  Future<String> commitDiagnosisFromContent({
    required String sessionId,
    required String fullContent,
    String? chapterContent,
    DiscoverySectionCard? discovery,
    int failedChunks = 0,
  }) async {
    _diagnosisFlowHandler.disabledSyndromeIds = disabledSyndromeIds;
    return _diagnosisFlowHandler.commitDiagnosisFromContent(
      sessionId: sessionId,
      fullContent: fullContent,
      chapterContent: chapterContent,
      discovery: discovery,
      failedChunks: failedChunks,
    );
  }

  ChatService({
    required SessionRepository sessionRepo,
    required TeachingStateRepository stateRepo,
    required DiagnosisRepository diagnosisRepo,
    required ReferenceCapability referenceRepo,
    required LlmClient llmClient,
    // X-041c：可选装配，不传则跳过 training_results 落库（不破坏现有测试构造）
    // D1/D2 Phase 2：可选装配，不传则无用户人格注入（行为零变化，同 trainingResultRepo）
    AppStateRepository? appStateRepo,
    TeachingCapability teaching = const TeachingCapabilityImpl(),
    // ★ U2（2026-09-15）：L2 路由迟滞器（会话级、纯内存）。可选装配，
    // 不传则自建 —— 不破坏既有测试构造（与 trainingResultRepo 同模式）。
    L2RouteHysteresis? routeHysteresis,
    // ADR-C74 K-1：诊断提交编排器，K-1 阶段 nullable（不破坏现有 30+ 测试构造）
    // ADR-C74 K-7：系统消息注入编排器，required（与 diagnosisCommitter 同模式）。
    // 「独立类 + DI」拆分路径，X-025-ARCH 教训复盘。
    required MessageInjector messageInjector,
    // ADR-C74 K-9：诊断流编排器，required（与 diagnosisCommitter / messageInjector 同模式）。
    // commitDiagnosisFromContent 公开委派 + parseAndPersist / commitDiagnosisAndSuggestions /
    // handleTrainingResult 内部三步委派。
    required DiagnosisFlowHandler diagnosisFlowHandler,
  }) : _sessionRepo = sessionRepo,
       _stateRepo = stateRepo,
       _diagnosisRepo = diagnosisRepo,
       _referenceRepo = referenceRepo,
       _llmClient = llmClient,
       _appStateRepo = appStateRepo,
       _teaching = teaching,
       _routeHysteresis = routeHysteresis ?? L2RouteHysteresis(),
       _messageInjector = messageInjector,
       _diagnosisFlowHandler = diagnosisFlowHandler;

  // ── B5（2026-10-06）：从 extension 收敛为独立类的两个协作对象 ──
  //
  // 原先两块（`ChatServiceDiagnosisFocus` 36 行 / `ChatServiceObservers` 32 行）
  // 是 extension，靠「跨对象访问私有成员」拿到 `_diagnosisRepo` 与 `_logSafeRun`。
  // 收敛后改为显式协作对象：依赖由构造注入，调用点不变（仅方法名前缀）。
  //
  // ⚠️ `_diagnosisFocus` 在**构造器之后**声明，因为它的 `onSafeRun` 回调要传
  //   本对象的 `_logSafeRun` 引用，而 Dart 初始化列表里不能引用 `this` 的方法 ——
  //   `late final` 兜住这一点（首次调用发生在发送消息时，远晚于构造）。
  late final ChatServiceDiagnosisFocus _diagnosisFocus =
      ChatServiceDiagnosisFocus(
        diagnosisRepo: _diagnosisRepo,
        onSafeRun: _logSafeRun,
      );

  /// 回复长度观测（B5：原 `ChatServiceObservers`，零依赖故无构造参数）。
  final ChatServiceReplyObserver _replyObserver =
      const ChatServiceReplyObserver();

  /// ★ ADR-0004 步 5 批 1：以下两个协议文本常量原在 extension
  ///   `ChatServiceSend` 内，抽诊断簇时被连带删除。提到 class 顶层是
  ///   因class 体要把它注入 `DiagnosisInjectionService`（extension 成员
  ///   在 class 体内不可见），而 Dart 允许 extension 读宿主 static
  ///   （已实测）⇒ 测试侧 `ChatServiceSend.kX` 调用形态不变。
  /// 实验验证：user 侧注入后 deepseek-v4-flash 稳定输出 [YS_DIAGNOSIS] 块。
  static const String kDiagnosisProtocolSuffix =
      '\n\n[输出要求·最高优先级]\n'
      '用户明确请求诊断。除正文回复外，必须在回复**最末尾**附加结构化诊断块，'
      '严格使用协议标记：\n'
      '[YS_DIAGNOSIS]\n'
      '{"syndromes": [{"syndrome_id": "P001", "name": "症候名称", "severity": "L2", '
      '"evidence": ["原文片段"], "explanation": "判定理由", '
      '"reader_impact": "可选：对读者的影响", '
      '"intervention_value": "high|medium|low（与 severity 独立，按干预价值三判据评定，缺省 low）", '
      '"form_fact_count": "可选：整数（仅量形式症候，如 P002）", '
      '"form_structure": "可选：expository|interruption|narrative（仅量形式症候）"}], '
      '"excluded": [{"syndrome_id": "P017", "reason": "排除理由（可选）"}], '
      '"suggested_actions": ["A009"], "confidence": 0.8, '
      '"root_cause_analysis": "根因（可选）", "next_focus": "下步焦点（可选）", '
      '"teaching_plan": {"current_teaching_focus_id": "P001", "focus_reason": "可选：为什么选它（一句话）", "next_step": "可选：识别出症候时的训练目标，如把情绪词换成具体动作（可观测：下一轮情绪词减少、细节增多）"}, '
      '"feedback_summary": "反馈总结（可选）", "suggested_phase": "阶段（可选）", '
      '"blocking_layer": "cognitive|text|structure|character|plot|none（必填枚举：本轮最高优先级卡点层；cognitive=作者对写作的理解本身有偏差）", '
      '"overall": {"verdict": "结构完整|基本完整|存在结构性缺口", "reasons": ["理由"], '
      '"keep": "最值得保持的一点", "priority": ["先改项"], "coverage": "基于已诊断 3/20 章"}}\n'
      '[/YS_DIAGNOSIS]\n'
      '块内容必须与正文结论一致，不得伪造症候。'
      '结构化卡只向学习者显示问题名称，编号是内部键；'
      '学习者若引用编号，按对应名称理解并自然衔接。'
      '诊断材料以100字为基线，仅适用于整章诊断：整章不足100字时不作诊断——不输出诊断块，'
      '转为以引导为主：帮学习者补足材料，或直接进入教学；选段诊断不受100字限制（选段门槛为20字）。'
      '不要使用 markdown 代码块（```）包裹诊断 JSON；'
      '必须用 [YS_DIAGNOSIS] 与 [/YS_DIAGNOSIS] 标记，不要省略。';

  /// ADR-C137 批2：完整章模式「按需介入」块（追加到消息序列末尾的 system 指令）。
  ///
  /// 注入条件：SendMessageOptions.wholeChapterModeActive == true（学员在写作页
  /// 激活「这一章我自己写」后，经 chat runner 透传）。非完整章路径不追加。
  ///
  /// R-009 形态（逐字锁定）：只给存在感 + 求助即答 + 边界重申；
  /// 不含任何代写句子/段落、打分、处方、达标线——块本身就是「最小介入」指令。
  static const String kWholeChapterMinimalSupportBlock =
      '# 按需介入（完整章模式）\n\n'
      '学员已主动声明「这一章我自己写」。在本章达到其自设字数目标前，保持最小介入：\n\n'
      '1. 存在感：让学员知道你在（一句「我在，随时叫我」即可），不主动点评、'
      '不主动给改法、不催更、不追问进度；\n'
      '2. 求助即答：仅当学员主动提问或求助时，才恢复正常介入、深入解答；'
      '学员这次开口即视为求助；\n'
      // R-027：R-009 边界重申引用约束目录单表，本通道另锁「不打分/不开处方」。
      '3. R-009 边界重申：${InjectionConstraints.r009NoWrite}本通道另不打分、不开处方。';

  ///
  /// **懒加载**（late final +惰性初始化）：构造期不建，因为其构造参数含两个
  /// **本类私有成员**的函数闭包（`_resolveDirectExplainThreshold` 属 C 簇、
  /// `_logSafeRun` 属 A 簇），构造期无法安全引用（会与 `final` 字段初始化顺序
  /// 纠缠）。首次使用时才建，此时所有字段已就绪。
  ///
  /// ⚠️ 循环依赖已避免：`kDiagnosisProtocolSuffix` 是本类的 static 常量，
  ///   新文件**不 import 本文件**（否则循环），改由下方构造时传入 ⇒ 协议文本
  ///   仍保持**单一真源**（不在新文件复制）。
  late final DiagnosisInjectionService _diagnosisService =
      DiagnosisInjectionService(
        diagnosisRepo: _diagnosisRepo,
        stateRepo: _stateRepo,
        flowHandler: _diagnosisFlowHandler,
        replyObserver: _replyObserver,
        resolveDirectExplainThreshold:
            _promptService.resolveDirectExplainThreshold,
        diagnosisProtocolSuffix: kDiagnosisProtocolSuffix,
        logSafeRun: _logSafeRun,
      );

  /// 最近一次诊断注入的五段读数（ADR-0009 · T-20261024-13 A 块）。
  ///
  /// `_diagnosisService` 是私有字段、测试够不到 ⇒ 这里转发一层。
  /// **只读**：生产判定不得依赖它（要用须另写 ADR）。
  @visibleForTesting
  InjectionSegments? get lastInjectionSegments =>
      _diagnosisService.lastSegments;

  /// ADR-0004 步 5 批 2：prompt 组装簇（C）已抽出为独立类 + DI。
  ///
  /// **懒加载**理由同 [_diagnosisService]：构造参数含 C/A 簇私有成员的闭包。
  /// `disabledSyndromeIds` 用**getter 注入**而非值注入——它是**可变字段**
  /// （`:101`，并在 `:155`/`:473` 同步给 `_diagnosisFlowHandler`），
  /// 值注入会留下陈旧快照 ⇒ 注入 `() => disabledSyndromeIds` 现取。
  late final PromptAssemblyService _promptService = PromptAssemblyService(
    teaching: _teaching,
    routeHysteresis: _routeHysteresis,
    messageInjector: _messageInjector,
    appStateRepo: _appStateRepo,
    readDisabledSyndromeIds: () => disabledSyndromeIds,
    logBudgetOutcome: _logBudgetOutcome,
    wholeChapterBlock: kWholeChapterMinimalSupportBlock,
  );

  /// ADR-0004 步 5 批 3：消息装配簇（B）+ 流程窗口簇（E）已抽出为独立类 + DI。
  ///
  /// E 簇是 B 簇的**下层**（`assembleSendContext` 调 `observeAndResolveFlow`），
  /// 不是并列簇⇒ 两簇同批搬出，E 作为 `MessageAssemblyService` 的内部方法。
  ///
  /// `_lastUserSendAtSec` 用**读写两个回调**注入而非把 Map 本身交出：
  /// E 簇会写它（`observeAndResolveFlow` 内 `[sessionId] = nowAtSec`），
  /// 传Map 等于把宿主状态所有权交出⇒ 所有权留在宿主。
  late final MessageAssemblyService _assemblyService = MessageAssemblyService(
    sessionRepo: _sessionRepo,
    diagnosisRepo: _diagnosisRepo,
    referenceRepo: _referenceRepo,
    diagnosisFocus: _diagnosisFocus,
    promptService: _promptService,
    prepareTeachingState:
        (String sessionId, TeachingSubphase? subphase, TeachingPhase phase) =>
            _prepareTeachingState(sessionId, subphase, phase),
    readLastSendAt: (String sessionId) => _lastUserSendAtSec[sessionId],
    writeLastSendAt: (String sessionId, int nowAtSec) =>
        _lastUserSendAtSec[sessionId] = nowAtSec,
  );

  // 引用内容预加载缓存（ADR-C74 K-7 迁至 MessageInjector：见 lib/services/message_injector.dart）

  // 批次59：心流判定——记录每个 session 最近一次用户消息发送时间（秒级）
  final Map<String, int> _lastUserSendAtSec = {};

  /// ★ U2（2026-09-15）：L2 路由迟滞状态（会话级、纯内存、不落库）。
  /// 消掉训练轮结束后 `updateSubphase(null)` 引起的自动回切。
  /// 见 lib/services/l2_route_hysteresis.dart。
  final L2RouteHysteresis _routeHysteresis;

  // 批次63（B62b）意图向量缓存位于 MessageInjector（ADR-C74 K-7 迁入；
  // ★ A-1 起由 injectTrailingHints 在**历史之后**注入，见该处注释）

  // ════════════ 会话/态度管理 ════════════

  // ★ 2026-10-06（N5 甲档）：原 `initSession()` 已删 —— 它是**生产零调用的死方法**
  //   （唯一调用方是测试），且其口径「listSessions() 全局取 updated_at 最新、
  //   无作品过滤」若被复用即会跨书串上下文。生产两条会话初始化路径均不走它：
  //   ① 写作页教练面板 → WritingCoachSessionBootstrapper.initSession()
  //      （按章隔离：findSessionForChapter）
  //   ② 聊天页 → session_providers._resolveSessionId()
  //      （显式目标 > LAST_SESSION_KEY > updated_at 最新 > 新建；chat 页
  //      设计上不感知作品维度，全局口径是有意语义，非疏漏）
  //   保留登记以防有人重新捡起这个无过滤口径。

  /// 加载会话的态度状态
  Future<
    ({
      AttitudeLevel attitude,
      TeachingPhase phase,
      String? activePersonaName,
      bool isAttitudeLocked,
    })
  >
  loadAttitudeState(String sessionId) async {
    final ts = await _stateRepo.getTeachingState(sessionId);
    // New session without a persisted attitude -> fall back to the global
    // active persona's attitude (not hard default gentle).
    final persistedLevel = AttitudeLevel.fromString(ts?.attitudeLevel);
    var attitude = persistedLevel ?? await _resolveGlobalAttitude();
    return (
      attitude: attitude,
      phase:
          TeachingPhase.fromString(ts?.currentPhase) ?? TeachingPhase.p0Engage,
      // 无持久态度且回退到全局激活人格时，带出激活人格名（自定义 → 显示名，系统 → null）。
      // 供聊天页菜单体现「当前教练」，消除「自定义了却显示温柔语气」的错觉。
      activePersonaName: persistedLevel == null
          ? await _resolveActivePersonaName()
          : null,
      // C129（断点 B）：会话是否已锁定自身态度（persistAttitude 写过
      // teaching_state.attitudeLevel）。锁定会话仍以此值为准，设置页改全局
      // 教练不影响它；UI 据此显示「本会话已锁定」徽标。
      isAttitudeLocked: persistedLevel != null,
    );
  }

  /// 全局激活人格名：用户自定义人格 → 其 name；系统预设 / 无 / 读失败 → null。
  Future<String?> _resolveActivePersonaName() async {
    final persona = await _promptService.resolveActivePersona();
    return persona?.name;
  }

  /// Global fallback for a new session with no persisted attitude.
  /// Resolves the active persona (system preset / custom) attitude;
  /// no AppStateRepository / read failure -> gentle (previous behavior).
  Future<AttitudeLevel> _resolveGlobalAttitude() async {
    final repo = _appStateRepo;
    if (repo == null) return AttitudeLevel.gentle;
    try {
      return await repo.resolveGlobalCoachAttitude();
    } catch (_) {
      return AttitudeLevel.gentle;
    }
  }

  /// 持久化态度切换
  Future<void> persistAttitude(String sessionId, AttitudeLevel attitude) async {
    await _stateRepo.persistAttitude(sessionId, attitude.value);
  }

  // ════════════ sendMessage 主链路 ════════════

  /// 发送消息并接收流式回复
  ///
  /// 流程：
  /// 1. 写入用户消息
  /// 2. 获取历史消息（含刚写入的 user）
  /// 3. 读取 teaching_state（subphase + beginner_level）
  /// 4. 加载活跃症候
  /// 5. buildSystemPromptV2 拼接 L1+L2
  /// 6. focus-resolver + training-evaluator + L3 结构化症候详情注入
  /// 7. streamChat 流式调用，拦截 [YS_DIAGNOSIS] 块
  /// 8. parseDiagnosis + validateDiagnosisOutput
  /// 9. addMessage(assistant)
  /// 10. 若有诊断：commitDiagnosis + phase-mapper resolver

  /// 批次6（6.3）：流式拦截标记最大长度（取全部被拦截标记的**最长值**）。
  /// 现值来源：`kTrainingStart='[YS_TRAINING]'`=**15**（ADR-C105 A1 新增，
  /// 此前最长者为 `kDiagnosisStart='[YS_DIAGNOSIS]'`=14）。
  ///
  /// ⚠️ 本常量**只影响 rescan 窗口的回退距离（性能）**，不承担正确性：
  ///   ① 「不泄漏半截标记」由 [_blockPendingPrefix] 保证（跨 chunk 暂缓转发）；
  ///   ② `indexOf` 的起点恒 ≤ `displayLength` ⇒ 任何起点 ≥ displayLength 的
  ///      标记必被发现，与窗口大小无关。
  /// 新增协议块时**照抄最长值**即可，但**必须**同步另外三处：
  /// ① [DiagnosisFlowHandler._stripProtocolBlocks]（含长文孪生
  /// `_persistOutlineAndStrip`）；② [_blockPendingPrefix]（流式半截暂缓）；
  /// ③ `teacher_service.dart` 的教师累积器与收尾剥离（二次流同口径），
  /// 否则会重演 ADR-C105 A1（协议块全仓无剥离/无拦截）。
  static const int _kMaxStreamMarkerLen = 15;

  /// 批次6（6.10）：fullContent 内存上限——超过则截断头部（协议块/诊断信息在
  /// 尾部，尾部价值最高；displayLength 同步左移保持索引一致）。
  /// 正常回复远低于上限，仅在极端超长流式时触发，防内存无限累积。
  static const int _kFullContentMaxLen = 200 * 1024;

  /// 取两个 index 中更早出现者（-1 视为不存在，返回另一个）
  static int _earliestMarkerIndex(int a, int b) {
    if (a == -1) return b;
    if (b == -1) return a;
    return a < b ? a : b;
  }

  /// 取多个 index 中最早出现者（-1 视为不存在；空列表返回 -1）。
  /// 与 [_blockPendingPrefix] 的 max-reduce 对偶，min-reduce 形式统一（CR-54）。
  static int _earliestMarkerIndexList(List<int> indexes) {
    if (indexes.isEmpty) return -1;
    return indexes.reduce(_earliestMarkerIndex);
  }

  /// 检查 fullContent 尾部是否命中任一协议块标记的某个前缀
  ///（[YS_DIAGNOSIS] / ```diagnosis / [YS_ENTITY] / [YS_FACT] / [YS_GENUI] /
  ///  [YS_TRAINING]），返回需暂缓转发的后缀长度（防分隔符跨 chunk 到达时误转发）
  ///
  /// ADR-C105 A1：`[YS_TRAINING]`（15 字符）此前**不在本表内** ⇒ 与前缀共享关系
  /// 导致半截标记被当作正文转发（实测：`#C105-1b①` 由「onStream 不含标记」断言抓获）。
  static int _blockPendingPrefix(String fullContent) {
    final diag = getPendingMarkerPrefix(fullContent);
    final mdDiag = _pendingPrefix(fullContent, kMarkdownDiagOpen);
    final outline = _pendingPrefix(fullContent, kOutlineStart);
    final fact = _pendingPrefix(fullContent, kFactStart);
    final genui = _pendingPrefix(fullContent, kGenuiStart);
    final training = _pendingPrefix(fullContent, kTrainingStart);
    return [
      diag,
      mdDiag,
      outline,
      fact,
      genui,
      training,
    ].reduce((a, b) => a > b ? a : b);
  }

  static int _pendingPrefix(String fullContent, String marker) {
    for (var len = marker.length - 1; len > 0; len--) {
      final prefix = marker.substring(0, len);
      if (fullContent.endsWith(prefix)) return len;
    }
    return 0;
  }

  // ════════════ 辅助方法 ════════════

  // ════════════ 辅助 API ════════════

  /// 加载会话的消息历史
  Future<List<Message>> loadMessages(String sessionId) async {
    return _sessionRepo.listMessages(sessionId);
  }

  /// 加载子阶段
  Future<TeachingSubphase?> loadSubphase(String sessionId) async {
    final ts = await _stateRepo.getTeachingState(sessionId);
    return TeachingSubphase.fromString(ts?.currentSubphase);
  }

  /// 设置子阶段（**用户动作驱动的显式入口**）
  ///
  /// ★ U2（2026-09-15）：显式变更同时清空 L2 路由迟滞状态 —— 否则
  /// 「跳过练习」（chat_reference_controller.handleSkipPractice → 本方法）
  /// 会被迟滞多留一轮训练语境，等于没听用户指令。
  ///
  /// 注意区分：训练轮结束后的**自动**回切走的是 `_stateRepo.updateSubphase`
  ///（diagnosis_flow_handler.dart:1144），不经此处 ⇒ 迟滞在那边正常生效。
  Future<void> setSubphase(String sessionId, TeachingSubphase? subphase) async {
    _routeHysteresis.reset(sessionId);
    await _stateRepo.updateSubphase(sessionId, subphase?.value);
  }

  // ════════════ 批次50 回复长度临时观测 ════════════

  // ════════════ 引用内容预加载 ════════════

  // 批次96-25：sendMessage 主流程逐字迁至 chat_service_send.dart 的
  // `_sendMessageCore`（extension 方法，保留 this 语义）。此处保留薄实例方法，
  // 以维持子类 override / 测试替身（_FakeChatService）的派发语义。
  Future<void> sendMessage(
    String sessionId,
    String content,
    SendMessageCallbacks callbacks,
    SendMessageOptions options, {
    TeachingSubphase? subphase,
  }) async {
    _diagnosisFlowHandler.disabledSyndromeIds = disabledSyndromeIds;
    await _sendMessageCore(
      sessionId,
      content,
      callbacks,
      options,
      subphase: subphase,
    );
  }
}

// K-9 移除: commitDiagnosisFromContent + _readOutlineEntityCount 已迁 DiagnosisFlowHandler
// B5（2026-10-06）：`extension ChatServiceDiagnosisFocus` 已收敛为独立类
// （见 lib/services/chat_service_diagnosis_focus.dart）

// ADR-C74 K-7 迁出至 MessageInjector：extension ChatServiceDiagnosisSupport
// 整块删除（仅含 _buildInterventionAdjustmentNote，迁入 MessageInjector._buildInterventionAdjustmentNote）

// ADR-C74 K-7 迁出至 MessageInjector：ChatServiceSendDiagnosisLock

// ADR-C74 K-7 迁出至 MessageInjector：ChatServiceSendInject

// ADR-C74 K-7 迁出至 MessageInjector：ChatServiceSendObservations

// B5（2026-10-06）：`extension ChatServiceObservers` 已收敛为独立类
// （见 lib/services/chat_service_diagnosis_focus.dart）

// ADR-C74 K-7 迁出至 MessageInjector：_preloadReferenceDetails
// （跟随 _injectReferences 迁入 lib/services/message_injector.dart）
// K-9 移除: _parseAndPersist 已迁 DiagnosisFlowHandler
// K-9 移除: _commitDiagnosisAndSuggestions + _handleTrainingResult 已迁 DiagnosisFlowHandler
/// TH 九批：主对话链路的埋点上下文。
///
/// **刻意不含 sessionId**：传入它需要给 `_streamLlm` 加形参、进而给
/// `_sendMessageCore` 的调用点加一行 —— 而后者 R-019 实测正好 50 行
/// （零余量），加一行即破限。本批立身之本是「不改既有代码」，故不为此
/// 改写既有结构；sessionId 留待经 `SendMessageOptions` 一次性引入。
const _kMainChatCallContext = LlmCallContext(purpose: LlmCallPurpose.mainChat);

extension ChatServiceSendRun on ChatService {
  Future<StreamOutcome> _streamLlm({
    required List<ChatMessage> messages,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
  }) async {
    // 8. 流式调用 + 拦截诊断块
    debugPrint('[ChatService] 步骤8: 开始 streamChat 调用...');
    // TH 九批：标注主对话链路（一次性标记，LlmClient 入口即消费）。
    _llmClient.markCallContext(_kMainChatCallContext);
    final sink = _ChatStreamFrameSink(callbacks.onStream);
    await _llmClient.streamChat(
      messages,
      sink.onFrame,
      cancelToken: options.cancelToken,
    );
    // ★ ADR-C105 v5（第 2 轮自检 P2-2）：流结束后补一次**全文**诊断标记判定
    // （流式阶段遇任一更早的标记即短路，其后的 [YS_DIAGNOSIS] 会扫不到）。
    sink.finalizeDiagnosisFlag();
    debugPrint(
      '[ChatService] 步骤8: streamChat 完成 | 总 chunk=${sink.streamChunkCount} | fullContent 长度=${sink.fullContent.length} | inDiagnosisBlock=${sink.inDiagnosisBlock}',
    );
    _reportOutputAssessment(sink.fullContent);
    return (
      fullContent: sink.fullContent,
      inDiagnosisBlock: sink.inDiagnosisBlock,
      sawDone: sink.sawDone,
    );
  }

  /// 入档批次：AI 输出轻量校验（空/重复 loop/元文本）——只留痕不截断，
  /// 阈值校准后再决定是否干预（写作场景误拦风险高于模型抽风）
  void _reportOutputAssessment(String fullContent) {
    if (fullContent.isEmpty) return;
    final assessment = assessLlmOutput(fullContent);
    if (!assessment.isProblematic) return;
    debugPrint(
      '[ChatService] 输出校验命中: ${assessment.detail} | blank=${assessment.isBlank} repeat=${assessment.hasRepetition} meta=${assessment.hasMetaText}',
    );
  }
}

/// 流式帧累积器 —— 自 `_streamLlm` 拆出的**独立类**（`T-20261029-02`）。
///
/// 职责单一：吃 `LlmClient.streamChat` 的每一帧，决定**哪些字符可以上屏**，
/// 并累积终态事实（`fullContent` / `sawDone` / `inDiagnosisBlock`）。不做 IO、
/// 不持有 LLM 句柄，依赖只有「上屏回调」一个 —— 这正是它与 `part` / `extension`
/// 伪拆分的分界（后者只把同一坨代码换个容器，职责与依赖都不变）。
///
/// 留在本文件而非独立文件：它读取 `ChatService` 的四个私有静态成员
/// （`_kFullContentMaxLen` / `_kMaxStreamMarkerLen` / `_earliestMarkerIndexList` /
/// `_blockPendingPrefix`），跨文件需把它们提为 public —— 那是把私有内部暴露给
/// 一个消费者，代价大于收益。
class _ChatStreamFrameSink {
  _ChatStreamFrameSink(this._emit);

  final void Function(String delta) _emit;

  String fullContent = '';

  // ADR-0010：终态判据 —— `isDone` 帧仅当某次尝试真见过 `[DONE]` 才投递
  // （LlmClient._flushIsDone「恰好一次」契约），缺失 ⇒ 对端主动关流。
  bool sawDone = false;

  // ★ 两个标志**刻意分离**（ADR-C105 v5 P1-2）：
  //   - `blockIntercepted`：已进入「协议块拦截模式」，从标记处起停止转发（**任何**标记）。
  //   - `inDiagnosisBlock`：本轮**确实发起了诊断**（仅 `[YS_DIAGNOSIS]` / ```diagnosis）。
  //     它下游喂给 `_recordDiagnosisOutcome(attempted:)`，契约（diagnosis_flow_handler
  //     .dart:288-289）明写是「AI 输出含 [YS_DIAGNOSIS] 块」。若被 `[YS_TRAINING]` /
  //     `[YS_OUTLINE]` / `[YS_FACT]` / `[YS_GENUI]` 置位，则纯训练轮会被误记为
  //     「发起诊断却失败」，连续 2 轮即插入「诊断失败卡」（用户可见误报）。
  bool inDiagnosisBlock = false;
  bool blockIntercepted = false;

  /// 已转发到 UI 的字符数（`fullContent` 游标；头部截断时同步左移）
  int displayLength = 0;
  int streamChunkCount = 0;

  void onFrame(LlmStreamResponse response) {
    if (response.isDone) {
      sawDone = true;
      debugPrint('[ChatService] 步骤8: streamChat 收到 [DONE]');
      return;
    }
    if (response.content.isEmpty) return;

    _appendDelta(response.content);
    if (blockIntercepted) return;

    // 先试「协议块标记」再试「半截标记暂缓」：前者一旦命中即接管，
    // 后者只在未命中时才需要计算。
    if (_interceptAtProtocolBlock()) return;
    _forwardSafeTail();
  }

  void _appendDelta(String delta) {
    streamChunkCount++;
    fullContent += delta;
    // 批次6（6.10）：内存上限截断——超限丢弃头部，displayLength 同步左移
    //（已转发内容不受影响，仅服务端解析缓冲降载）
    if (fullContent.length > ChatService._kFullContentMaxLen) {
      final overflow = fullContent.length - ChatService._kFullContentMaxLen;
      fullContent = fullContent.substring(overflow);
      displayLength = (displayLength - overflow).clamp(0, fullContent.length);
      debugPrint(
        '[ChatService] 步骤8: fullContent 超上限截断头部 $overflow 字符（上限 ${ChatService._kFullContentMaxLen}）',
      );
    }
    if (streamChunkCount <= 3 || streamChunkCount % 10 == 0) {
      debugPrint(
        '[ChatService] 步骤8: chunk#$streamChunkCount | delta="${delta.length > 30 ? '${delta.substring(0, 30)}...' : delta}" | fullLen=${fullContent.length}',
      );
    }
  }

  /// 拦截诊断块、大纲记忆块（[YS_ENTITY]）、事实块（[YS_FACT]）、
  /// GENUI 块（[YS_GENUI]）、训练判定块（[YS_TRAINING]，ADR-C105 A1）：
  /// 任一标记出现即从该处起不再转发，避免原始协议 JSON 泄漏到流式展示。
  ///
  /// 批次6（6.3）：O(n²) → O(n)——安全区已转发到 displayLength，标记只可能
  /// 出现在末尾 ≤ 最大标记长的窗口内（含跨 chunk 拼接），从窗口起点起搜，
  /// 避免每 chunk 对全量 fullContent 做多次 indexOf 扫描。
  bool _interceptAtProtocolBlock() {
    final scanStart = displayLength > ChatService._kMaxStreamMarkerLen
        ? displayLength - ChatService._kMaxStreamMarkerLen + 1
        : 0;
    final diagMarkerIndex = fullContent.indexOf(kDiagnosisStart, scanStart);
    final mdDiagMarkerIndex = fullContent.indexOf(kMarkdownDiagOpen, scanStart);
    final outlineMarkerIndex = fullContent.indexOf(kOutlineStart, scanStart);
    final factMarkerIndex = fullContent.indexOf(kFactStart, scanStart);
    final genuiMarkerIndex = fullContent.indexOf(kGenuiStart, scanStart);
    final trainingMarkerIndex = fullContent.indexOf(kTrainingStart, scanStart);
    final markerIndex = ChatService._earliestMarkerIndexList([
      diagMarkerIndex,
      mdDiagMarkerIndex,
      outlineMarkerIndex,
      factMarkerIndex,
      genuiMarkerIndex,
      trainingMarkerIndex,
    ]);
    if (markerIndex == -1) return false;

    final newDisplay = fullContent.substring(displayLength, markerIndex);
    if (newDisplay.isNotEmpty) _emit(newDisplay);
    displayLength = markerIndex;
    blockIntercepted = true;
    // 只有诊断类标记才置 `inDiagnosisBlock`（成败计数用），
    // 其余协议块（大纲 / 事实 / GENUI / 训练）只切拦截模式。
    if (markerIndex == diagMarkerIndex || markerIndex == mdDiagMarkerIndex) {
      inDiagnosisBlock = true;
    }
    debugPrint(
      '[ChatService] 步骤8: 检测到协议块标记，切换到拦截模式 | displayLength=$displayLength | 诊断块=${inDiagnosisBlock ? "是" : "否"}',
    );
    return true;
  }

  void _forwardSafeTail() {
    final pendingLen = ChatService._blockPendingPrefix(fullContent);
    final safeEnd = pendingLen > 0
        ? fullContent.length - pendingLen
        : fullContent.length;
    if (safeEnd > displayLength) {
      final newDisplay = fullContent.substring(displayLength, safeEnd);
      if (newDisplay.isNotEmpty) _emit(newDisplay);
      displayLength = safeEnd;
    }
  }

  /// ★ ADR-C105 v5（第 2 轮自检 P2-2）：补一次**全文**诊断标记判定。
  /// 流式阶段只把「最早出现的标记」与诊断标记比对，而一旦任一标记命中即
  /// `blockIntercepted` 短路 ⇒ 若 `[YS_TRAINING]` / `[YS_OUTLINE]` 等
  /// **排在诊断块之前**，其后的 `[YS_DIAGNOSIS]` 在整个流里都扫不到 ⇒
  /// `inDiagnosisBlock` 漏置位（**假阴性**：真诊断失败不计入，少插失败卡）。
  /// 这里在流结束后对完整回复补判一次，使语义与契约（「输出含 [YS_DIAGNOSIS] 块」
  /// ⇒ attempted）字面一致；O(n) 一次，与 `parseDiagnosis` 的判定同源。
  void finalizeDiagnosisFlag() {
    if (!inDiagnosisBlock &&
        (fullContent.contains(kDiagnosisStart) ||
            fullContent.contains(kMarkdownDiagOpen))) {
      inDiagnosisBlock = true;
    }
  }
}

// ignore_for_file: invalid_use_of_protected_member

/// sendMessage 主流程实现（批次96-25 从宿主逐字迁出，行为零变更）。
/// 命名为 _sendMessageCore 以避免遮蔽宿主保留的薄实例方法 sendMessage，
/// 从而维持子类 override / 测试替身（_FakeChatService）的派发语义。
/// teaching state 解析结果（R-019 拆出，供 _sendMessageCore 使用）。
typedef _TeachingContext = ({
  TeachingSubphase? subphase,
  bool isBeginner,
  BeginnerLevel? beginnerLevel,
  TeachingPhase phase,
});

/// sendMessageCore 装配完成后的完整发送上下文（R-019 拆出）。
typedef _SendContext = ({
  List<ChatMessage> messages,

  /// ADR-C84：本次落库的用户消息 id（发送后立即上屏用）
  String userMessageId,
  ReferenceItem? primaryRef,
  String? chapterContent,
  String? trainingSyndromeId,
  List<ActiveProblemView> activeProblems,
  TeachingSubphase? currentSubphase,
  bool rapidFire,
  bool flowBypassed,

  /// D-2/S4：终局预算闸门的阶段索引（追加链只追加/原位替换，索引全程有效）
  Map<String, List<int>> stageIndexes,
});

extension ChatServiceSend on ChatService {
  // ★ ADR-0004 步 5 批 1：以下两个 static 常量原位于 D 簇成员区间内，
  //   抽 DiagnosisInjectionService 时被连带删除，此处**逐字恢复原位**。
  //   它们的归属是「协议文本真源」，不属于诊断链的逻辑，故随 extension 保留。

  Future<void> _sendMessageCore(
    String sessionId,
    String content,
    SendMessageCallbacks callbacks,
    SendMessageOptions options, {
    TeachingSubphase? subphase,
  }) async {
    _logSendStart(sessionId, content, options);
    try {
      // 1-7. 用户消息落库 + 上下文装配（R-019 第二层编排拆出）
      // （ADR-0004 步 5 批 3：B+E 簇已抽出独立类，此处改调服务）
      final ctx = await _assemblyService.assembleSendContext(
        sessionId: sessionId,
        content: content,
        options: options,
        subphase: subphase,
        nowAtSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      // ADR-C84：用户消息落库即通知 UI 上屏（不等 AI 回复）
      await _notifyUserMessagePersisted(ctx, callbacks);
      // ADR-C82：诊断意图 → user 消息侧注入诊断协议 + 请求结构观测
      // （ADR-0004 步 5 批 1：诊断簇已抽出独立类，此处改调服务）
      await _applyDiagnosisInjection(ctx, content, options, sessionId);
      _attachUserAttachments(ctx.messages, options); // C147 图片挂最后 user 消息
      // D-2/S4 终局闸门：追加链（协议/全文/全貌/fading/附件）全部计费（M1）。
      _assemblyService.applyFinalBudgetGate(ctx.messages, ctx.stageIndexes);
      // 8. 流式调用 + 拦截诊断块（R-019：提取为 _streamLlm）
      final streamResult = await _streamLlm(
        messages: ctx.messages,
        callbacks: callbacks,
        options: options,
      );
      // 9-11. 解析 + 提交 + 训练 + onComplete（ADR-C74 K-9 迁至 DiagnosisFlowHandler）
      // （ADR-0004 步 5 批 1：诊断簇已抽出独立类 + R-019 减负，此处改调本文件
      //   的转接 helper `_runDiagnosisFlow`，避免主链被 13 行参数撑过 50 行）
      await _runDiagnosisFlow(
        sessionId: sessionId,
        ctx: ctx,
        content: content,
        stream: streamResult,
        callbacks: callbacks,
        options: options,
      );
    } catch (e) {
      _handleSendError(e, callbacks, options);
    }
  }

  /// 9-11 诊断流程转接（ADR-0004 步 5 批 1：R-019 减负，从 `_sendMessageCore`
  /// 抽出）。与 [_applyDiagnosisInjection] 同性质——**纯参数转接**，逻辑在
  /// `DiagnosisInjectionService.runDiagnosisFlow` 内；这里只把 `_SendContext`
  /// 的 6 个字段摊平（该typedef 是本文件私有，独立类看不到）。
  Future<void> _runDiagnosisFlow({
    required String sessionId,
    required _SendContext ctx,
    required String content,
    required StreamOutcome stream,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
  }) async {
    await _diagnosisService.runDiagnosisFlow(
      sessionId: sessionId,
      content: content,
      stream: stream,
      primaryRef: ctx.primaryRef,
      chapterContent: ctx.chapterContent,
      trainingSyndromeId: ctx.trainingSyndromeId,
      activeProblems: ctx.activeProblems,
      currentSubphase: ctx.currentSubphase,
      rapidFire: ctx.rapidFire,
      flowBypassed: ctx.flowBypassed,
      callbacks: callbacks,
      options: options,
    );
  }

  /// ADR-C82 诊断注入编排（ADR-0004 步 5 批 1：R-019 减负，从 `_sendMessageCore`
  /// 抽出）。诊断簇本身已搬进 [DiagnosisInjectionService]，此处只做**参数转接**：
  /// 把 `_SendContext` 的两个字段（`messages` / `activeProblems`）摊平传入 ——
  /// `_SendContext` 是本文件私有 typedef，独立类看不到它（详见方案 §9）。
  Future<void> _applyDiagnosisInjection(
    _SendContext ctx,
    String content,
    SendMessageOptions options,
    String sessionId,
  ) async {
    await _diagnosisService.applyDiagnosisInjection(
      messages: ctx.messages,
      content: content,
      options: options,
      sessionId: sessionId,
      hasDiagnosisContext: _diagnosisService.hasDiagnosisContext(
        options: options,
        activeProblems: ctx.activeProblems,
      ),
    );
  }

  /// ADR-C84：落库的用户消息回调 UI 上屏（流式中断/失败也保证消息可见）。
  Future<void> _notifyUserMessagePersisted(
    _SendContext ctx,
    SendMessageCallbacks callbacks,
  ) async {
    if (callbacks.onUserMessagePersisted == null) return;
    final userMessage = await _sessionRepo.getMessage(ctx.userMessageId);
    if (userMessage != null) {
      callbacks.onUserMessagePersisted!(userMessage);
    }
  }

  /// 把 SendMessageOptions.attachmentBlocks 合并到最后一条 user 消息的
  /// contentBlocks（text 块保留诊断注入后的正文 + image_url 块）。无附件则零改动。
  void _attachUserAttachments(
    List<ChatMessage> messages,
    SendMessageOptions options,
  ) {
    final blocks = options.attachmentBlocks;
    if (blocks == null || blocks.isEmpty) return;
    final lastUser = messages.lastIndexWhere((m) => m.role == 'user');
    if (lastUser < 0) return;
    final m = messages[lastUser];
    messages[lastUser] = ChatMessage(
      role: m.role,
      content: m.content,
      contentBlocks: [ChatContentBlock.text(m.content), ...blocks],
    );
  }

  /// 读取并解析 teaching state（批次6 M2：DB currentPhase 优先）。
  /// 返回阶段/等级上下文（R-019 拆出）。
  ///
  /// ★ B6-N（2026-10-06）`beginnerLevel` 的来源改为「tier 优先」：
  ///   `teaching_state.beginner_level` 是**冷启动一次性自评**（用户改不了）；
  ///   而成长页/设置页的「你写到哪了？」三档（`DiagnosisPrefs.tier`）此前
  ///   **零消费**——只驱动后缀词。现按「显式选择优先」让 tier 覆盖它，
  ///   接入**已有的**分级诊断库链路（`message_injector` 的层级注入 +
  ///   `focus_resolver` 的 focus 排序），零 schema 改动、零 prompt 正文改动
  ///   ⇒ **不触 R-027**。
  ///   ⚠️ **不写库**：tier 覆盖只在本次调用内存中生效——写
  ///   `teaching_state.beginner_level` 会污染那列「入门自评」的语义
  ///   （它有 CHECK 约束且被冷启动流程当采集目标）。
  ///   详见 `lib/services/diagnosis_tier_bridge.dart` 头注（含与 2026-09-26
  ///   「方案 A」决策的关系：桥接**不生成禁用集**，仍走软引导通道）。
  Future<_TeachingContext> _prepareTeachingState(
    String sessionId,
    TeachingSubphase? fallbackSubphase,
    TeachingPhase fallbackPhase,
  ) async {
    TeachingSubphase? currentSubphase = fallbackSubphase;
    bool isBeginner = false;
    BeginnerLevel? beginnerLevel; // 批次60：技能层级软引导用
    var effectivePhase = fallbackPhase;
    try {
      final ts = await _stateRepo.getTeachingState(sessionId);
      if (ts != null) {
        currentSubphase =
            fallbackSubphase ?? TeachingSubphase.fromString(ts.currentSubphase);
        final level = ts.beginnerLevel;
        // B6-N：tier 覆盖 beginner_level（理由见本函数 doc 注 + bridge 头注）
        final prefs = await _appStateRepo?.getDiagnosisPrefs();
        beginnerLevel = resolveBeginnerLevelFromTier(
          tier: prefs?.tier,
          beginnerLevel: BeginnerLevel.fromString(level),
        );
        // isBeginner 与 beginnerLevel 必须**同源**（同处派生），否则用户选
        // 「想被挑刺」却仍被新手门控 ⇒ 门控与实际层级不一致。
        isBeginner =
            beginnerLevel != null &&
            beginnerLevel != BeginnerLevel.n4Independent &&
            beginnerLevel != BeginnerLevel.n3Diagnose;
        final dbPhase = TeachingPhase.fromString(ts.currentPhase);
        if (dbPhase != null) effectivePhase = dbPhase;
      }
    } catch (e, st) {
      _logSafeRun('getTeachingState+解析失败', e, st);
      currentSubphase = fallbackSubphase;
    }
    return (
      subphase: currentSubphase,
      isBeginner: isBeginner,
      beginnerLevel: beginnerLevel,
      phase: effectivePhase,
    );
  }

  /// 区分「用户主动取消」与「真实失败」（取消走 onCancelled，其余走 onError）。
  void _handleSendError(
    Object e,
    SendMessageCallbacks callbacks,
    SendMessageOptions options,
  ) {
    debugPrint('[ChatService] sendMessage 异常: $e');
    final cancelled =
        e is LlmRequestCancelledException ||
        (options.cancelToken?.isCancelled ?? false);
    if (cancelled) {
      callbacks.onCancelled?.call();
    } else {
      final msg = e is Exception ? e.toString() : '发送失败';
      callbacks.emitError(msg, classifyDiagnosisFailureError(e));
      _logSendFailure(e, options);
    }
  }

  /// 发送失败落库留痕（ADR-C84 / A2）——实现已迁至 `diagnosis_failure_reason.dart`（该文件是收发两侧 event 键的唯一真源）。
  void _logSendFailure(Object e, SendMessageOptions options) {
    recordSendFailureLog(
      error: e,
      phase: options.phase.value,
      attitude: options.attitude.value,
    );
  }

  /// 记录 sendMessage 入口调试信息（R-019 拆出）。
  void _logSendStart(
    String sessionId,
    String content,
    SendMessageOptions options,
  ) {
    debugPrint(
      '[ChatService] sendMessage 开始 | session=$sessionId | contentLen=${content.length} | phase=${options.phase} | attitude=${options.attitude}',
    );
  }

  /// 预算闸门结果日志 + X-040 PHI 素材缺失提示（R-019 拆出）。
  void _logBudgetOutcome(
    BudgetGuardReport guardReport,
    List<ChatMessage> messages,
  ) {
    if (guardReport.triggered) {
      debugPrint(
        '[ChatService] 预算闸门触发降级: 裁 ${guardReport.droppedMessageCount} 条'
        '（${guardReport.droppedStages.join('、')}）'
        ' | ${guardReport.totalBefore}→${guardReport.totalAfter} tokens',
      );
    } else if (guardReport.overWarning) {
      debugPrint(
        '[ChatService] 预算超警告线未裁剪: ~${guardReport.totalBefore}'
        ' > ${(TokenEstimate.maxBudget * TokenEstimate.warningRatio).round()}',
      );
    }
    // C17：release 下 debugPrint 不可见 ⇒ 旁路落 error_logs，事后可查「本轮
    // 是否触发降级、裁了哪几段」。只放 stage 名/token 数，绝不放 prompt 正文。
    if (guardReport.triggered || guardReport.overWarning) {
      recordBudgetOutcomeLog(guardReport);
    }
    if (guardReport.dropped) {
      // S1（R2）：素材/观察段缺失提示生成迁入 StageDropNotice（ADR-C74
      // 三步法，chat_service 零净增）。X-040 素材文案逐字不变（回归测试
      // 冻结）；ruleDetectors 为新增的知情截断提示（Q0 裁定）。
      final notice = StageDropNotice.build(
        guardReport.droppedStages,
        countByStage: guardReport.droppedCountByStage,
      );
      if (notice != null) {
        messages.add(ChatMessage(role: 'system', content: notice));
      }
    }
  }

  /// SafeRun 降级统一留痕（CR-53）。
  ///
  /// 本类的失败路径一律「不阻断主流程」——异常已被 catch 处理、不会上抛，
  /// 按 V1.4 P0-2 处置判据缺的是**留痕**不是捕获。此前只有 debugPrint，
  /// 而 release 构建不输出 → 生产环境这些降级全程静默、无法归因。
  /// 保留 debugPrint（开发期即时可见）+ captureError 落 error_logs。
  /// 同模式实现见 diagnosis_committer.dart:166 / message_injector.dart:398 及
  /// message_injector_{profile,setting,world,fact,observation,reference,diagnosis,training}.dart
  /// —— 现共 11 份分散实现（含 diagnosis_flow_handler 的 onSafeRun 回调形），
  /// 仍不抽公用 helper，逐文件独立维护（C1-5 第 3 批后按文件边界改写，不再钉单一 lag 行号）。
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

/// C17：预算降级 / 超警告线的旁路留痕（可单测接缝）。
///
/// release 下 debugPrint 无效 ⇒ 仅 debugPrint 会让「本轮是否触发降级、裁了哪
/// 几段」在发布版完全不可观测。这里旁路写一条 info/api 行，`event='llm_budget'`
/// （查询侧据 C14 三态分派把它从调用统计里排除）。只放 stage 名 / token 数，
/// **绝不放 prompt 正文**（R-029）；captureError 自身做 A12 脱敏。
@visibleForTesting
void recordBudgetOutcomeLog(BudgetGuardReport r) {
  ErrorHandler.instance.captureError(
    level: 'info',
    category: 'api',
    message: '[budget] triggered=${r.triggered} overWarning=${r.overWarning}',
    context: <String, dynamic>{
      'event': 'llm_budget',
      'triggered': r.triggered,
      'overWarning': r.overWarning,
      'totalBefore': r.totalBefore,
      'totalAfter': r.totalAfter,
      'droppedStages': r.droppedStages,
      'droppedMessageCount': r.droppedMessageCount,
    },
  );
}
