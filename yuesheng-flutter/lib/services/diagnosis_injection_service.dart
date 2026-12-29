// ─────────────────────────────────────────────────────────────
// DiagnosisInjectionService — 诊断协议注入 + 诊断流程（ADR-0004 步 5 批 1）
//
// 从 `ChatServiceSend` extension 抽出的**独立类 + DI**（ADR-0004 §2 R-3）。
// 原状：`extension ChatServiceSend on ChatService` 1193 行（`chat_service.dart:653`
// -1845），其中本文件承接 13 个成员（约 392 行），是全仓唯一超限 extension 块。
//
// ADR-0024 A 刀（2026-12-19）：注入装配簇（Q2 协议注入链 + Q3 块装配）整体
// 抽成独立类 [DiagnosisInjectionAssembler]，本类保留公开面一行转发；诊断主控流
// （解析 / 提交 / 训练 / 收尾）仍留在本类。
//
// 为什么以「诊断簇」作第一个切口（实测调用图，非按名字猜簇）：
//   · 诊断簇与 prompt 注入簇（C）之间**零交叉调用** ⇒ 切口最干净；
//   · 外部只被 `ChatService._sendMessageCore` 调一次（`_applyDiagnosisInjection`
//     与 `_runDiagnosisFlow`）⇒ 无双向依赖；
//   · 内部是一条自洽链：`_applyDiagnosisInjection → _injectDiagnosisFor →
//     _injectDiagnosisProtocolAndLog → _maybeInjectDiagnosisProtocol →
//     {_buildDirectExplainBlock, _buildFadingBlock}`（链体现 assembler 内）。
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

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/config/svc_copy.dart'
    show kDiagnosisNoSourceNotice, NoSourceReason;
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/services/chat_context_builder.dart'
    show ReferenceItem;
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/chat_service_diagnosis_focus.dart';
import 'package:writingcoach/services/diagnosis_flow_handler.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_source.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/services/chat_gates.dart';
import 'package:writingcoach/services/injection_segments.dart'
    show InjectionSegments;
import 'package:writingcoach/services/diagnosis_injection_assembler.dart';

/// 诊断簇服务：从 ChatService 抽出的独立类（构造依赖全部注入，无隐式全局）。
class DiagnosisInjectionService {
  DiagnosisInjectionService({
    required DiagnosisRepository diagnosisRepo,
    required TeachingStateRepository stateRepo,
    required DiagnosisFlowHandler flowHandler,
    required this._replyObserver,
    required this._resolveDirectExplainThreshold,
    required String diagnosisProtocolSuffix,
    required void Function(String label, Object error, StackTrace stack)
    logSafeRun,
  }) : _flow = flowHandler {
    _assembler = DiagnosisInjectionAssembler(
      diagnosisRepo: diagnosisRepo,
      stateRepo: stateRepo,
      resolveDirectExplainThreshold: _resolveDirectExplainThreshold,
      diagnosisProtocolSuffix: diagnosisProtocolSuffix,
      logSafeRun: logSafeRun,
      recordSegments: (seg) => lastSegments = seg,
    );
  }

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

  /// 注入装配簇协作者（ADR-0024 A 刀抽出）。
  late final DiagnosisInjectionAssembler _assembler;

  // ── 协议注入链（转发 assembler）───────────────────────────────────────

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
    await _assembler.applyDiagnosisInjection(
      messages: messages,
      content: content,
      options: options,
      sessionId: sessionId,
      hasDiagnosisContext: hasDiagnosisContext,
    );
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
    required DiagnosisSource? source,
    required SendMessageOptions options,
  }) async {
    return _flow.hasDiagnosisSource(
      sessionId: sessionId,
      primaryRef: primaryRef,
      chapterContent: source?.text,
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
    // T-20261219-05：注入层构造一次值对象，闸 / 提交 / 观察下游只读。
    final source = diagnosisSourceFromInjection(
      chapterContent: chapterContent,
      chapterFullText: options.chapterFullText,
    );
    // 步骤 10 空响应提前结束（onError 已触发，等价原 return）
    if (parsed.aborted) return;

    // T-20261208-07 落库来源闸：仅当本轮解析出诊断时才判来源；普通回复（无诊断）
    await _continueAfterParse(
      sessionId: sessionId,
      content: content,
      parsed: parsed,
      primaryRef: primaryRef,
      source: source,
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
    required DiagnosisSource? source,
    required String? trainingSyndromeId,
    required List<ActiveProblemView> activeProblems,
    required TeachingSubphase? currentSubphase,
    required bool rapidFire,
    required bool flowBypassed,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
    required bool sawDone,
  }) async {
    if (!await _passesDiagnosisSourceGate(
      sessionId: sessionId,
      parsed: parsed,
      primaryRef: primaryRef,
      source: source,
      options: options,
      callbacks: callbacks,
    )) {
      return;
    }
    await _commitDiagnosisAndSuggestions(
      sessionId: sessionId,
      content: content,
      source: source,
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

  /// T-20261208-07 来源闸：解析出诊断但无来源 ⇒ 不进提交序列、不插卡、不记失败。
  ///
  /// 2026-12-28（真机导出 `会话记录-新建会话-2026-12-28.json` 回归）：原闸把
  /// 「会话绑了书」当成「有可诊断正文」——书级会话（chapterId 为空）发一句
  /// `@书` 时本轮 chapterContent 为 null，闸却以 `pass=binding` 放行，
  /// 于是落了一条 `chapterChars=0` 的诊断，摘要卡还给出「本次未发现显著问题」。
  /// 口径修正：无论绑定与否，**本轮必须有实际正文**（章正文或全文）才允许落诊断。
  Future<bool> _passesDiagnosisSourceGate({
    required String sessionId,
    required ParseAndPersistResult parsed,
    required ReferenceItem? primaryRef,
    required DiagnosisSource? source,
    required SendMessageOptions options,
    required SendMessageCallbacks callbacks,
  }) async {
    if (parsed.diagnosis == null) return true;
    final hasText =
        source != null || (options.chapterFullText?.trim().isNotEmpty ?? false);
    if (!hasText ||
        !await _passesSourceGate(
          sessionId: sessionId,
          primaryRef: primaryRef,
          source: source,
          options: options,
        )) {
      await _blockNoSource(
        messageId: parsed.messageId,
        visibleText: parsed.displayContent,
        callbacks: callbacks,
      );
      return false;
    }
    return true;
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

  /// 来源闸拦截（T-20261208-07）：已落 assistant 行**保留模型原话**，只不进提交序列、
  /// 不插诊断卡、不记失败态。仅当本轮可见回复为空时，才落无源说明占位，避免气泡空白。
  ///
  /// 2026-12-28 口径（真机导出 `会话记录-新建会话-2026-12-28.json` 回归）：
  /// 旧实现无条件把整句气泡替换成 [kDiagnosisNoSourceNotice]——但这一轮 prompt 侧
  /// 经作品引用注入了目录 + 前 2 章截断预览（近万字预算），模型手里有材料，原话里
  /// 可能带有效点评；整句抹掉会把有效点评一并吞掉。故改为：原话原样保留，仅空回复
  /// 兜底一句说明。
  Future<void> _blockNoSource({
    required String messageId,
    required String visibleText,
    required SendMessageCallbacks callbacks,
  }) async {
    final kept = visibleText.trim();
    final notice = kept.isEmpty
        ? kDiagnosisNoSourceNotice(NoSourceReason.chapterBodyUnavailable)
        : null;
    try {
      if (notice != null) {
        await _flow.replaceMessageContent(messageId, notice);
      }
    } catch (e, st) {
      ErrorHandler.instance.captureError(
        level: 'error',
        category: 'diagnosis',
        message: '[T-20261208-07] 拦截说明文案落库失败',
        context: <String, dynamic>{'messageId': messageId},
        stack: st.toString(),
      );
    }
    callbacks.onComplete(notice ?? visibleText, messageId);
  }

  /// 材料三源闸（AC-1）：正文 → 全文 → null；用户提示词不是候选源（不收 content）。
  /// T-20261219-05：内部走 [DiagnosisSource] 值对象，不再各自兜底。
  static String? resolveMaterialText(String? chapter, String? fullText) =>
      diagnosisSourceFromInjection(
        chapterContent: chapter,
        chapterFullText: fullText,
      )?.text;

  /// 诊断提交 + Teacher suggestion + GenUI 卡片 + 回复长度观测（R-019 拆出）。
  Future<void> _commitDiagnosisAndSuggestions({
    required String sessionId,
    required String content,
    // T-20261219-05：待诊断文本来自注入层构造的 [DiagnosisSource]；
    // 此前 `?? content` 把 13 字提示词当章正文。
    required DiagnosisSource? source,
    // 由 dynamic 收窄为 ParseAndPersistResult：严格模式下 4 处字段访问会报
    required ParseAndPersistResult parsed,
    required ReferenceItem? primaryRef,
    required bool rapidFire,
    required bool flowBypassed,
    required SendMessageCallbacks callbacks,
    required SendMessageOptions options,
    required TeachingSubphase? currentSubphase,
  }) async {
    // AC-1（T-20261218-06）：观察材料走值对象，用户提示词 `content` 绝不入参。
    await _flow.commitDiagnosisAndSuggestions(
      sessionId: sessionId,
      diagnosis: parsed.diagnosis,
      messageId: parsed.messageId,
      primaryRef: primaryRef,
      teacherResult: parsed.teacherResult,
      rapidFire: rapidFire,
      flowBypassed: flowBypassed,
      genuiComponents: parsed.genuiComponents,
      materialText: source?.text,
      // 两源闸：基准由值对象派生；用户提示词 content 绝不入参。
      quoteBasis: source?.quoteBasis,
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
      // 关6 排查：块是否出现过（只进丢弃日志，不改判定）
      hadTrainingProtocolBlock: parsed.hadTrainingProtocolBlock,
    );
    // T-20261224-18 截断静默成功闸：半截正文又没解析出诊断 ⇒ 不再当成功收尾，
    // 走失败出口（error_logs 留痕 + 失败卡，重试复用既有失败卡能力）。
    // 顺序：失败卡必须在 onComplete 刷新消息之前落库，否则本轮 store 不刷新、卡不上屏。
    await _recordTruncationFailureIfNeeded(
      sessionId: sessionId,
      parsed: parsed,
      sawDone: sawDone,
      callbacks: callbacks,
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

  /// T-20261224-18：截断静默成功闸 —— 未见 `[DONE]`、有半截正文且未解析出诊断
  /// ⇒ 登记传输层失败（留痕 + 失败卡）；其余情形分类器返回 null，保持既有口径。
  Future<void> _recordTruncationFailureIfNeeded({
    required String sessionId,
    required ParseAndPersistResult parsed,
    required bool sawDone,
    required SendMessageCallbacks callbacks,
  }) async {
    final truncReason = classifyTruncationFailure(
      sawDone: sawDone,
      hasContent: parsed.finalContent.isNotEmpty,
      hasDiagnosis: parsed.diagnosis != null,
    );
    if (truncReason == null) return;
    await _flow.recordTransportFailure(
      sessionId: sessionId,
      reason: truncReason,
      failureContent: parsed.finalContent,
      onMarkLastUserFailed: callbacks.onDiagnosisFailureMarked,
    );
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
