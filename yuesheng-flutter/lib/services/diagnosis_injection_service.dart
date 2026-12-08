// ─────────────────────────────────────────────────────────────
// DiagnosisInjectionService — 诊断协议注入 + 诊断流程（ADR-0004 步 5 批 1）
//
// 从 `ChatServiceSend` extension 抽出的**独立类 + DI**（ADR-0004 §2 R-3）。
// 原状：`extension ChatServiceSend on ChatService` 1193 行（`chat_service.dart:653`
// -1845），其中本文件承接 13 个成员（约 392 行），是全仓唯一超限 extension 块。
//
// 为什么以「诊断簇」作第一个切口（实测调用图，非按名字猜簇）：
//   · 诊断簇与 prompt 注入簇（C）之间**零交叉调用** ⇒ 切口最干净；
//   · 外部只被 `ChatService._sendMessageCore` 调一次（`_applyDiagnosisInjection`
//     与 `_runDiagnosisFlow`）⇒ 无双向依赖；
//   · 内部是一条自洽链：`_applyDiagnosisInjection → _injectDiagnosisFor →
//     _injectDiagnosisProtocolAndLog → _maybeInjectDiagnosisProtocol →
//     {_buildDirectExplainBlock, _buildFadingBlock}`。
//
// ★ 为何 `_hasDiagnosisContext` 只收 `activeProblems`（而非整个 ctx）：
//   `_SendContext` 是 `chat_service.dart:639` 的**文件私有 typedef**，独立类看不到
//   它。实测该判定只需 `ctx.activeProblems`（另加 `options.chapterFullText`），
//   `_applyDiagnosisInjection` 只需 `ctx.messages` ⇒ **只传这两个字段**，
//   不动 `_SendContext` 的可见性、不扩大公开面。
//
// ★ 为何 `_resolveDirectExplainThreshold` 与 `_logSafeRun` 是**函数注入**：
//   二者分别是 C 簇（prompt 注入）与 A 簇（发送主链）的私有成员。Dart 中独立类
//   **无法访问**其他类的私有成员 ⇒ 必须由构造参数传入函数类型。这是 ADR-0004
//   §2 R-3「独立类 + DI」里 DI 的真实含义，不是泛指「传几个对象」。
//
// R-019：本文件所有函数均 ≤50 行（`_runDiagnosisFlow` 51 行处见下方拆分说明）。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint, immutable;
import 'package:writingcoach/config/injection_constraints.dart';
import 'package:writingcoach/config/svc_copy.dart'
    show kDiagnosisNoSourceNotice;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/services/prompt_sanitizer.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/chat_service_diagnosis_focus.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/feedback_tier.dart';
import 'package:writingcoach/services/intent_classifier.dart';
import 'package:writingcoach/services/chat_gates.dart';

/// 诊断簇服务：从 ChatService 抽出的独立类（构造依赖全部注入，无隐式全局）。
class DiagnosisInjectionService {
  DiagnosisInjectionService({
    required this._diagnosisRepo,
    required this._stateRepo,
    required DiagnosisFlowHandler flowHandler,
    required this._replyObserver,
    required this._resolveDirectExplainThreshold,
    required this._diagnosisProtocolSuffix,
    required this._logSafeRun,
  }) : _flow = flowHandler;

  final DiagnosisRepository _diagnosisRepo;
  final TeachingStateRepository _stateRepo;
  final DiagnosisFlowHandler _flow;

  /// 最近一次**真的发生了**的注入的五段读数（ADR-0009 · T-20261024-13 A 块）。
  ///
  /// ★ 只写不读：生产判定**不得**依赖它（若要用须另写 ADR）。
  ///   存在的唯一理由：`directExplain` / `fadingBlock` 由私有异步方法按会话
  ///   状态生成，测试侧无法复算二者边界 ⇒ 没有这个观察点就**只能量整条**，
  ///   而整条 1583 里 1511 是系统注入 ⇒ 学员正文一变长就假红。
  ///
  /// ⚠️ 这里**不加** `@visibleForTesting`：本仓其它 lib 文件要经
  ///   `ChatService.lastInjectionSegments` 转发（跨文件访问会触发
  ///   `invalid_use_of_visible_for_testing_member`），对外唯一入口由那个
  ///   转发 getter 上的注解约束。
  InjectionSegments? lastSegments;
  final ChatServiceReplyObserver _replyObserver;

  /// C 簇成员提升为函数注入（跨簇私有成员不可访问）。
  final Future<int> Function() _resolveDirectExplainThreshold;

  /// `ChatService.kDiagnosisProtocolSuffix`（ADR-C82 协议文本）注入。
  ///
  /// ★ 为什么不直接 import `chat_service.dart`：那个常量是 `ChatService` 的
  ///   static 成员，而 `chat_service.dart` 会 import 本文件（宿主持有本服务实例）
  ///   ⇒ 直接引用会形成**循环 import**。故由宿主在建服务时传入，
  ///   协议文本仍保持**单一真源**（不在本文件复制一份）。
  final String _diagnosisProtocolSuffix;

  /// A 簇成员提升为函数注入（跨簇私有成员不可访问）。
  final void Function(String label, Object error, StackTrace stack) _logSafeRun;

  // ── 协议注入链 ─────────────────────────────────────────────────────────

  /// 诊断协议注入编排（ADR-C82 + TH 五批判据）。
  ///
  /// TH 五批：判据并入「会话级诊断上下文」—— 教学场景的通用措辞
  ///（「这段怎么改」）不再注入协议，避免落库诊断 + 二次 Teacher 调用。
  Future<void> applyDiagnosisInjection({
    required List<ChatMessage> messages,
    required String content,
    required SendMessageOptions options,
    required String sessionId,
    required bool hasDiagnosisContext,
  }) async {
    await _injectDiagnosisFor(
      messages,
      content,
      options.chapterFullText,
      hasDiagnosisContext: hasDiagnosisContext,
      sessionId: sessionId,
    );
  }

  Future<void> _injectDiagnosisFor(
    List<ChatMessage> messages,
    String content,
    String? chapterFullText, {
    required bool hasDiagnosisContext,
    required String sessionId,
  }) async {
    await _injectDiagnosisProtocolAndLog(
      messages,
      content,
      chapterFullText: chapterFullText,
      hasDiagnosisContext: hasDiagnosisContext,
      sessionId: sessionId,
    );
  }

  /// 原版（删除前）会对 >40 字符消息打前 20 + 后 20 字符 —— 含用户原文片段，
  /// 触X-040 PHI P2 风险（debug 日志被外发/截图即泄漏用户输入）。
  Future<void> _injectDiagnosisProtocolAndLog(
    List<ChatMessage> messages,
    String content, {
    String? chapterFullText,
    required bool hasDiagnosisContext,
    required String sessionId,
  }) async {
    await _maybeInjectDiagnosisProtocol(
      messages,
      content,
      chapterFullText: chapterFullText,
      hasDiagnosisContext: hasDiagnosisContext,
      sessionId: sessionId,
    );
    debugPrint(
      '[ChatService] ADR-C82 请求结构: ${messages.map((m) => "${m.role}[${m.content.length}]").join(" | ")}',
    );
  }

  /// 诊断意图 → user 消息侧注入诊断协议（ADR-C82；R-019 ≤50 行）。
  ///
  /// TH 五批：判据不只有措辞 —— 弱信号措辞需 [hasDiagnosisContext] 佐证，
  /// 否则教学场景的「这段怎么改」会误触发注入（后果见 intent_classifier）。
  ///
  /// ★ ADR-0005 意图硬门（2026-10-12）：措辞判据与意图判据**合并裁决** ——
  ///   旧结构下「好的，哪里不好」（闲聊 + 弱信号 + 有上下文）会同时收到
  ///   「不要发起诊断」的意图指令与诊断协议块，两类指令同帧矛盾。
  ///   现由 [shouldInjectDiagnosisProtocol] 统一裁决：显式强信号任何意图
  ///   都放行；弱信号仅 compose/revise 放行。意图在本处用**同一纯函数**
  ///   现算（与 `message_injector._injectUserIntentVector` 同输入同输出），
  ///   不穿 4 层签名 —— `_SendContext` 是本文件看不到的私有 typedef，
  ///   穿参会把可见性问题搬进发送主链。
  ///
  /// ★ 2026-10-04 症状格式污染修复（真机 0.4.1 反馈：说问题时出现
  /// 「【（症状名）】：（症状说明）」）。根因不在模型，在**同一条 user 消息里
  /// 混了三套标记**：协议块用 `[YS_DIAGNOSIS]`、全貌块用 `【】` 标题、
  /// 清单项又用「序号. [P005] 名——落在哪句」。模型在「直接说问题」模式下
  /// 一旦命中全貌分支（症候数 ≥ threshold，默认 5）就会把三种格式混编。
  /// 学员看到的是「AI 在念内部协议」，教学感直接崩掉。
  /// 修法是**纯格式层，不动协议、不动选 P 能力**（见_buildDirectExplainBlock）。
  Future<void> _maybeInjectDiagnosisProtocol(
    List<ChatMessage> messages,
    String content, {
    String? chapterFullText,
    required bool hasDiagnosisContext,
    required String sessionId,
  }) async {
    final intent = classifyUserIntent(content);
    if (!shouldInjectDiagnosisProtocol(
      content,
      intent: intent,
      hasDiagnosisContext: hasDiagnosisContext,
    )) {
      // 过程可见（R-022）：门拦下一次「本会注入」的请求必须留痕，
      // 否则硬门成为第二个静默行为变更（无从读数、无从归因）。
      if (isDiagnosisRequest(
        content,
        hasDiagnosisContext: hasDiagnosisContext,
      )) {
        debugPrint(
          '[ChatService] ADR-0005 意图硬门：命中诊断措辞但意图=${intent.value}'
          '（非显式强信号）⇒ 跳过协议注入',
        );
      }
      return;
    }
    final lastUser = messages.lastIndexWhere((m) => m.role == 'user');
    if (lastUser < 0) return;
    final m = messages[lastUser];
    // 批次98：诊断全文运行时注入（不落库）—— 对话历史只展示简洁消息，
    // AI 侧仍收到全文；历史重放不含全文（避免长对话被整章内容稀释）。
    // ★ D-1 修复（2026-10-14）：清洗调用在 appendHistoryAndConstraints（步骤7）
    //   执行，而本方法在其后（chat_service._sendMessageCore 步骤7.5）才把整章
    //   正文拼入 user 消息 ⇒ 正文此前从未过 sanitizeUserContent，伪指令
    //   （<system>/[INST]/整行 ---）可借正文直达模型。现复用同一纯函数在
    //   **拼接前**清洗（零 prompt 文案改动，不触 R-027）；「## 待诊断全文」
    //   标题即为正文与其他内容之间的既有分隔边界，沿用不动。
    final fullTextBlock = chapterFullText == null || chapterFullText.isEmpty
        ? ''
        : '\n\n## 待诊断全文\n\n${sanitizeUserContent(chapterFullText)}';
    final directExplain = await _buildDirectExplainBlock();
    // ADR-C134：fading 支架渐退 override 块（运行时条件注入；无复发/失败 → ''）。
    final fadingBlock = await _buildFadingBlock(sessionId);
    final seg = _segmentsOf(m, fullTextBlock, directExplain, fadingBlock);
    messages[lastUser] = ChatMessage(role: m.role, content: seg.assembled);
  }

  /// 把当前拼接要素固化成五段并**记住**（ADR-0009 · 观察点唯一写入处）。
  ///
  /// R-019 说明：独立成函数**不是为凑行数**（本仓明令禁止机械拆分）——
  /// `_maybeInjectDiagnosisProtocol` 本已贴上限，而「分段建模 + 观察点写入」
  /// 本身是独立职责：体积判据靠它取段级读数，与「决定注不注入」是两件事。
  InjectionSegments _segmentsOf(
    ChatMessage m,
    String fullTextBlock,
    String directExplain,
    String fadingBlock,
  ) {
    final seg = InjectionSegments(
      studentBody: m.content,
      fullTextBlock: fullTextBlock,
      protocolSuffix: _diagnosisProtocolSuffix,
      directExplain: directExplain,
      fadingBlock: fadingBlock,
    );
    lastSegments = seg;
    return seg;
  }

  /// 全貌清单块（症状数 ≥ 阈值时逐条列全部症候，让学员选）。  ///
  /// R-019：2026-10-04 从 [_maybeInjectDiagnosisProtocol] 拆出 —— 那个函数因
  /// 本修复的论证注释涨到 57 行（上限 50）。拆的是**独立职责 + 独立失败模式**
  ///（它要 await 阈值、且是唯一带格式约束的地方），不是为凑行数的机械切分。
  ///
  /// 格式约束（2026-10-04，三条缺一不可）：
  ///  ① 标题用方括号族（与 `[YS_DIAGNOSIS]` 同族），消掉 `【】`；
  ///  ② 清单项**显式声明为纯文本、禁用任何括号包裹**；
  ///  ③ 正面追加「不要把症候名用括号括起来」，堵住混编。
  /// 保留 `[P005]` 仍是必须 —— 学员回「先练 P005」要能被
  /// message_injector._parseUserFocusFromMessage 的 P00x 正则命中，
  /// 否则系统会静默丢弃学员的选择、回退到 AI 自挑的顶优先级。
  Future<String> _buildDirectExplainBlock() async {
    final threshold = await _resolveDirectExplainThreshold();
    return '\n\n[全貌呈现]\n'
        '（全貌模式是密度约束的唯一例外：${InjectionConstraints.fullPictureException}'
        '选完一条后回到常规密度「一次只抛一个点」。）\n'
        '若本次识别出的症候数量 ≥ $threshold：\n'
        '1. 用编号列出全部症候——每条写成一行，行首是「序号. [P005] 症候名称」，'
        '破折号后接「落在哪一句」，如「1. [P005] 对话生硬——落在哪句」，**不要给改法**；\n'
        '2. 列表里每条就是一行普通文字，**不要把症候名用括号括起来**，'
        '也不要写成「症状名：说明」这种键值对；\n'
        '3. 末尾问一句"这些都在，你想先动哪个"，把选择权交给学员；\n'
        '4. 学员选定一条后，才对那一条展开"怎么改"（走正常教学流程）。\n'
        '若少于 $threshold，按正常教学方式聚焦讲解 1-2 条。';
  }

  /// ADR-C134/C139：fading 介入层级块（运行时条件注入）。
  ///
  /// ADR-C139（D1 修复）：不再因「无复发」提前返回 '' —— 改为始终输出三档介入
  /// 契约块，使 c=0「指认根因 + 受限示范单句」在纯首次诊断时可达（此前 c=0 返回
  /// null → LLM 转引导式追问、无示范句）。复发明细仅 prior≥1 时追加；仓储查询
  /// 失败仍降级 ''。R-028：诊断仓储为边界层，try/catch 降级留痕，不阻断主链路。
  Future<String> _buildFadingBlock(String sessionId) async {
    try {
      final recurrence = await _diagnosisRepo.countConfirmedDiagnosesBySyndrome(
        sessionId,
      );
      final eligibility = await _resolveFadingEligibility(sessionId);
      return buildFadingBlock(recurrence, eligibility) ?? '';
    } catch (e, st) {
      _logSafeRun('fading 块装配失败（降级不注入）', e, st);
      return '';
    }
  }

  /// ADR-C134：学员反馈资格裁决 —— 仅 N3/N4 独立级视为 highStable（可用引导提问）；
  /// 教学状态取不到 / 偏低级一律降级 all（低水平/消沉不得用提问类，安全方向）。
  Future<FeedbackEligibility> _resolveFadingEligibility(
    String sessionId,
  ) async {
    try {
      final ts = await _stateRepo.getTeachingState(sessionId);
      final level = BeginnerLevel.fromString(ts?.beginnerLevel);
      if (level == BeginnerLevel.n3Diagnose ||
          level == BeginnerLevel.n4Independent) {
        return FeedbackEligibility.highStableOnly;
      }
    } catch (e, st) {
      _logSafeRun('fading 资格裁决失败（降级 all）', e, st);
    }
    return FeedbackEligibility.all;
  }

  /// 本轮是否处于**诊断上下文** —— 确定性信号，不由措辞反推（TH 五批）。
  ///
  /// ① 本轮携带待诊断全文 ⇒ 「诊断本章 / 选中文本」入口；
  /// ② 会话已产生活跃症候 ⇒ 此前诊断成功过（含诊断后续轮、反馈、重试）。
  ///
  /// 二者皆否即为教学 / 自由对话轮次 ⇒ 弱信号措辞不参与诊断判定。
  ///
  /// ★ 只收 `activeProblems`（原实现收整个 `_SendContext`，见文件头说明）。
  bool hasDiagnosisContext({
    required SendMessageOptions options,
    required List<ActiveProblemView> activeProblems,
  }) {
    if (options.chapterFullText?.isNotEmpty ?? false) return true;
    return activeProblems.isNotEmpty;
  }

  /// 区分「用户主动取消」与「真实失败」（取消走 onCancelled，其余走 onError）。
  bool resolveDiagnosisOnly(String content) {
    final diagnosisOnly = isDiagnosisOnlyRequest(content);
    if (diagnosisOnly) {
      debugPrint('[ChatService] FT-22: 检测到「只诊断」边界声明，跳过 teacher 建议');
    }
    return diagnosisOnly;
  }

  // ── 诊断流程（9-11：解析 + 提交 + 训练 + onComplete）────────────────────

  /// 来源闸（T-20261208-07）：本轮解析出诊断但无任何可诊断来源时返回 false。
  Future<bool> _passesSourceGate({
    required String sessionId,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required SendMessageOptions options,
  }) async {
    return _flow.hasDiagnosisSource(
      sessionId: sessionId,
      primaryRef: primaryRef,
      chapterContent: chapterContent,
      options: options,
    );
  }

  /// 9-11 诊断解析 + 提交 + 训练 + onComplete（ADR-C74 K-9，R-019 收尾 helper）。
  Future<void> runDiagnosisFlow({
    required String sessionId,
    required String content,
    required StreamOutcome stream,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required bool rapidFire,
    required bool flowBypassed,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
  }) async {
    final parsed = await _parseAndPersistDiagnosis(
      sessionId: sessionId,
      content: content,
      fullContent: stream.fullContent,
      inDiagnosisBlock: stream.inDiagnosisBlock,
      primaryRef: primaryRef,
      chapterContent: chapterContent,
      callbacks: callbacks,
      options: options,
    );
    // 步骤 10 空响应提前结束（onError 已触发，等价原 return）
    if (parsed.aborted) return;

    // T-20261208-07 落库来源闸：仅当本轮解析出诊断时才判来源；普通回复（无诊断）
    await _continueAfterParse(
      sessionId: sessionId,
      content: content,
      parsed: parsed,
      primaryRef: primaryRef,
      chapterContent: chapterContent,
      trainingSyndromeId: trainingSyndromeId,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      rapidFire: rapidFire,
      flowBypassed: flowBypassed,
      callbacks: callbacks,
      options: options,
      sawDone: stream.sawDone,
    );
  }

  /// 解析之后：来源闸 → 诊断提交 + 教师建议 → 训练收尾（R-019 拆出，控函数行数）。
  Future<void> _continueAfterParse({
    required String sessionId,
    required String content,
    required ParseAndPersistResult parsed,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required bool rapidFire,
    required bool flowBypassed,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
    required bool sawDone,
  }) async {
    // T-20261208-07 来源闸：解析出诊断但无来源 ⇒ 不进提交序列、不插卡、不记失败。
    if (parsed.diagnosis != null &&
        !await _passesSourceGate(
          sessionId: sessionId,
          primaryRef: primaryRef,
          chapterContent: chapterContent,
          options: options,
        )) {
      await _blockNoSource(parsed.messageId, callbacks);
      return;
    }

    await _commitDiagnosisAndSuggestions(
      sessionId: sessionId,
      content: content,
      parsed: parsed,
      primaryRef: primaryRef,
      rapidFire: rapidFire,
      flowBypassed: flowBypassed,
      callbacks: callbacks,
      options: options,
      currentSubphase: currentSubphase,
    );
    await _finishTrainingAndComplete(
      sessionId: sessionId,
      content: content,
      parsed: parsed,
      sawDone: sawDone,
      trainingSyndromeId: trainingSyndromeId,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      callbacks: callbacks,
      options: options,
    );
  }

  Future<ParseAndPersistResult> _parseAndPersistDiagnosis({
    required String sessionId,
    required String content,
    required String fullContent,
    required bool inDiagnosisBlock,
    required ReferenceItem? primaryRef,
    required String? chapterContent,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
  }) async {
    // FT-22：检测「只诊断不要建议」边界声明，命中则跳过 teacher stream
    final diagnosisOnly = resolveDiagnosisOnly(content);
    // P0-1：解析 directExplain 阈值透传给 Teacher 门控 —— 症候数 ≥ 阈值时本轮
    // 只列名+问先动哪个，跳过 Teacher 抢先给改法（等学员选定后再展开）。
    final directExplainThreshold = await _resolveDirectExplainThreshold();
    return _flow.parseAndPersist(
      sessionId: sessionId,
      fullContent: fullContent,
      inDiagnosisBlock: inDiagnosisBlock,
      primaryRef: primaryRef,
      chapterContent: chapterContent,
      callbacks: callbacks,
      options: options,
      diagnosisOnly: diagnosisOnly,
      directExplainThreshold: directExplainThreshold,
    );
  }

  /// 来源闸拦截（T-20261208-07）：已落 assistant 行改成说明文案；不进提交序列、
  /// 不插诊断卡、不记失败态。
  Future<void> _blockNoSource(
    String messageId,
    SendMessageCallbacks callbacks,
  ) async {
    try {
      await _flow.replaceMessageContent(messageId, kDiagnosisNoSourceNotice);
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'diagnosis',
        message: '[T-20261208-07] 拦截说明文案落库失败',
        context: <String, dynamic>{'messageId': messageId},
        stack: st.toString(),
      );
    }
    callbacks.onComplete(kDiagnosisNoSourceNotice, messageId);
  }

  /// 诊断提交 + Teacher suggestion + GenUI 卡片 + 回复长度观测（R-019 拆出）。
  Future<void> _commitDiagnosisAndSuggestions({
    required String sessionId,
    required String content,
    // 由 dynamic 收窄为 ParseAndPersistResult：严格模式下 4 处字段访问会报
    // argument_type_not_assignable。实参本就是该类型 ⇒ 纯类型层修正、零行为变更。
    required ParseAndPersistResult parsed,
    required ReferenceItem? primaryRef,
    required bool rapidFire,
    required bool flowBypassed,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
    required TeachingSubphase? currentSubphase,
  }) async {
    await _flow.commitDiagnosisAndSuggestions(
      sessionId: sessionId,
      diagnosis: parsed.diagnosis,
      messageId: parsed.messageId,
      primaryRef: primaryRef,
      teacherResult: parsed.teacherResult,
      rapidFire: rapidFire,
      flowBypassed: flowBypassed,
      genuiComponents: parsed.genuiComponents,
      materialText: content,
    );
    // 批次 50 临时测量：回复长度观测（仅 debug 留痕不干预）
    _replyObserver.observeReplyLength(
      parsed.displayContent,
      content,
      options.attitude,
      currentSubphase,
    );
  }

  /// 训练结果解析 + teaching_history 写入 + onComplete（R-019 拆出）。
  Future<void> _finishTrainingAndComplete({
    required String sessionId,
    required String content,
    // 同 _commitDiagnosisAndSuggestions：dynamic → 具体类型（严格模式
    // argument_type_not_assignable ×4）。
    required ParseAndPersistResult parsed,
    required bool sawDone,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
  }) async {
    await _flow.handleTrainingResult(
      sessionId: sessionId,
      currentSubphase: currentSubphase,
      displayContent: parsed.displayContent,
      userContent: content,
      trainingSyndromeId: trainingSyndromeId,
      activeProblems: activeProblems,
      callbacks: callbacks,
      // ADR-C105 A1：协议块的模型自主判定（在 parseAndPersist 内从 fullContent 解析）
      trainingResult: parsed.trainingResult,
      selfAssessment: options.trainingSelfAssessment,
    );
    await callbacks.onComplete(parsed.finalContent, parsed.messageId);
    // ADR-0010 / ADR-0011：内容已落库，**不走 onError**（那条会清空已显示的字）；
    // 只打「未见 [DONE]」标记 —— 对端主动关流时这条回复可能不完整。
    // 顺序：先落库（跨重启保留）→ 后通知 UI（内存 + 气泡状态行）。
    if (!sawDone && parsed.finalContent.isNotEmpty) {
      await _persistTruncatedMark(parsed.messageId);
      callbacks.onStreamTruncated?.call(parsed.messageId);
    }
    debugPrint('[ChatService] sendMessage 完成 | onComplete 已触发');
  }

  /// ADR-0011：断流标记落库。失败**只留痕不上抛** ——
  /// 外层 `_sendMessageCore` 的 catch 会走 `_handleSendError` → `setError()`
  /// 清空 `streamingContent`，把用户已看到的字抹掉（撞 R-009）。
  /// 最坏结果退回 ADR-0010 的内存态（本次会话可见、重启不可见）。
  Future<void> _persistTruncatedMark(String messageId) async {
    try {
      await _flow.markMessageTruncated(messageId);
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'diagnosis',
        message:
            '[ADR-0011] 断流标记落库失败（UI 仍通知，退回内存态）'
            ' | messageId=$messageId',
        context: <String, dynamic>{'messageId': messageId, 'error': '$e'},
        stack: st.toString(),
      );
    }
  }
}

/// 注入后 user 消息的**五段读数**（ADR-0009 · T-20261024-13 A 块）。
///
/// ★ 段 = **拼接边界**，不是文本分隔符。
///   不用「空行分段」：空行属于正文内容，段数会随学员输入变化 ⇒ 上限钉不住。
///   顺序固定 = 拼接顺序（`segmentCount` 是段数自检的唯一真源）。
///
/// ★ 为什么单独建模而不是就地拼字符串：体积红线要按段计量（正文变长不该红、
///   系统注入变胖必须红），而 `directExplain` / `fadingBlock` 由私有异步方法
///   按会话状态生成 ⇒ 只有在这里把边界固化成结构，测试才拿得到段级读数。
@immutable
class InjectionSegments {
  const InjectionSegments({
    required this.studentBody,
    required this.fullTextBlock,
    required this.protocolSuffix,
    required this.directExplain,
    required this.fadingBlock,
  });

  /// ① 学员正文（原样，未注入）
  final String studentBody;

  /// ② 章节全文块（无全文时为 `''`）
  final String fullTextBlock;

  /// ③ 诊断协议后缀（`kDiagnosisProtocolSuffix` 单一真源，本文件不复制）
  final String protocolSuffix;

  /// ④ 直接解释支架（运行时条件注入，可为 `''`）
  final String directExplain;

  /// ⑤ 渐退支架（ADR-C134，运行时条件注入，可为 `''`）
  final String fadingBlock;

  /// 段数的唯一真源 —— 判据用它做自检（缺段 = 没量到，不许静默只判前 N 段）。
  static const int segmentCount = 5;

  /// 装配：`'\n\n'` **只**插在第 ②/③ 段之间（与 ADR-0009 之前的拼接式逐字节等价）。
  String get assembled =>
      '$studentBody$fullTextBlock\n\n$protocolSuffix$directExplain$fadingBlock';

  /// 按拼接顺序取各段 —— 供判据/测试逐段遍历（顺序即真源，勿另行硬编码）。
  List<String> get byIndex => [
    studentBody,
    fullTextBlock,
    protocolSuffix,
    directExplain,
    fadingBlock,
  ];

  static const List<String> names = [
    'studentBody',
    'fullTextBlock',
    'protocolSuffix',
    'directExplain',
    'fadingBlock',
  ];
}
