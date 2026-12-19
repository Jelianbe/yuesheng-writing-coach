// ─────────────────────────────────────────────────────────────
// DiagnosisInjectionAssembler — 诊断协议注入 + 块装配簇（ADR-0024 A 刀）
//
// 由 `DiagnosisInjectionService` 抽出的注入装配簇（Q2 协议注入链 + Q3 块装配），
// 独立类 + 构造注入（ADR-0004 §2 R-3 同形态）。原状背景见
// `diagnosis_injection_service.dart` 文件头注释；本类只承载注入装配职责，
// 诊断主控流（解析 / 提交 / 训练 / 收尾）仍留在父类。
//
// 内部链：`applyDiagnosisInjection → _injectDiagnosisFor →
// _injectDiagnosisProtocolAndLog → _maybeInjectDiagnosisProtocol →
// {_buildDirectExplainBlock, _buildFadingBlock}`。
// ─────────────────────────────────────────────────────────────

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:writingcoach/config/injection_constraints.dart';
import 'package:writingcoach/data/repositories/diagnosis_repository.dart';
import 'package:writingcoach/data/repositories/teaching_state_repository.dart';
import 'package:writingcoach/services/llm_client.dart' show ChatMessage;
import 'package:writingcoach/types/teaching_types.dart';
import 'package:writingcoach/services/prompt_sanitizer.dart';
import 'package:writingcoach/services/chat_message_types.dart';
import 'package:writingcoach/services/feedback_tier.dart';
import 'package:writingcoach/services/intent_classifier.dart';
import 'package:writingcoach/services/input_integrity.dart';
import 'package:writingcoach/services/injection_segments.dart'
    show InjectionSegments;

/// 注入装配簇：协议注入链 + 全貌 / fading 块装配（构造依赖全部注入，无隐式全局）。
class DiagnosisInjectionAssembler {
  DiagnosisInjectionAssembler({
    required this._diagnosisRepo,
    required this._stateRepo,
    required this._resolveDirectExplainThreshold,
    required this._diagnosisProtocolSuffix,
    required this._logSafeRun,
    required this._recordSegments,
  });

  final DiagnosisRepository _diagnosisRepo;
  final TeachingStateRepository _stateRepo;

  /// C 簇成员提升为函数注入（跨簇私有成员不可访问）。
  final Future<int> Function() _resolveDirectExplainThreshold;

  /// `ChatService.kDiagnosisProtocolSuffix`（ADR-C82 协议文本）注入。
  ///
  /// ★ 为什么不直接 import `chat_service.dart`：那个常量是 `ChatService` 的
  ///   static 成员，而 `chat_service.dart` 会 import 本类（宿主持有父类实例）
  ///   ⇒ 直接引用会形成**循环 import**。故由宿主在建父类时传入，
  ///   协议文本仍保持**单一真源**（不在本文件复制一份）。
  final String _diagnosisProtocolSuffix;

  /// A 簇成员提升为函数注入（跨簇私有成员不可访问）。
  final void Function(String label, Object error, StackTrace stack) _logSafeRun;

  /// 五段读数观察点回写（父类持有公开字段 `lastSegments`，经此回调落回）。
  final void Function(InjectionSegments?) _recordSegments;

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
    _emitInputIntegrity(chapterFullText, seg.assembled);
  }

  /// 源面最小只读通路（2026-12-11）：判一次「章正文首尾双指纹在不在实际发出
  /// 的这段 user 文本里」，只打一行日志 —— 不写库、不进 prompt、不参与结论、
  /// 不阻断。拆成方法是为守住 R-019 单函数 ≤50 行。
  void _emitInputIntegrity(String? chapterText, String outgoingText) =>
      reportInputIntegrity(
        stage: 'diagnosis',
        chapterText: chapterText,
        outgoingText: outgoingText,
      );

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
    _recordSegments(seg);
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
}
