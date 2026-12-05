# -*- coding: utf-8 -*-
"""P2 收尾：_injectContext / _loadSessionContext 拆分（R-019 ≤50 行硬上限）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"
d = open(p, encoding="utf-8").read()

# ── 1. _injectContext：把 profile→references→chapter→outline 抽为 _injectBaseContext ──
A = """    required TeachingPhase phase,
  }) async {
    await _messageInjector.injectProfileAndIntents(
      sessionId: sessionId,
      content: content,
      messages: messages,
      markStage: markStage,
    );
    final refCtx = await _messageInjector.injectReferences(
      sessionId: sessionId,
      messages: messages,
      markStage: markStage,
    );
    final primaryRef = refCtx.primaryRef;
    final chapterContent = refCtx.chapterContent;
    await _messageInjector.injectChapterObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _messageInjector.injectOutlineFactsAndFiles(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    // P2-9：FSRS 复习调度（P3 档，activeProblems 数据与注入同源）
    await _messageInjector.injectReviewSchedule(
      sessionId: sessionId,
      phase: phase,
      messages: messages,
      markStage: markStage,
    );
    final trainingSyndromeId = await _messageInjector.injectDiagnosisLock(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      beginnerLevel: beginnerLevel,
      messages: messages,
      markStage: markStage,
    );
    return (
      primaryRef: primaryRef,
      chapterContent: chapterContent,
      trainingSyndromeId: trainingSyndromeId,
    );
  }"""
N = """    required TeachingPhase phase,
  }) async {
    final base = await _injectBaseContext(
      sessionId: sessionId,
      content: content,
      messages: messages,
      markStage: markStage,
    );
    // P2-9：FSRS 复习调度（P3 档，activeProblems 数据与注入同源）
    await _messageInjector.injectReviewSchedule(
      sessionId: sessionId,
      phase: phase,
      messages: messages,
      markStage: markStage,
    );
    final trainingSyndromeId = await _messageInjector.injectDiagnosisLock(
      sessionId: sessionId,
      content: content,
      activeProblems: activeProblems,
      currentSubphase: currentSubphase,
      beginnerLevel: beginnerLevel,
      messages: messages,
      markStage: markStage,
    );
    return (
      primaryRef: base.primaryRef,
      chapterContent: base.chapterContent,
      trainingSyndromeId: trainingSyndromeId,
    );
  }

  /// P2 收尾：基础注入链（画像 → 引用 → 章节观察 → 大纲事实/文件）。
  Future<({String? primaryRef, String? chapterContent})> _injectBaseContext({
    required String sessionId,
    required String content,
    required List<ChatMessage> messages,
    required void Function(String) markStage,
  }) async {
    await _messageInjector.injectProfileAndIntents(
      sessionId: sessionId,
      content: content,
      messages: messages,
      markStage: markStage,
    );
    final refCtx = await _messageInjector.injectReferences(
      sessionId: sessionId,
      messages: messages,
      markStage: markStage,
    );
    final primaryRef = refCtx.primaryRef;
    final chapterContent = refCtx.chapterContent;
    await _messageInjector.injectChapterObservations(
      sessionId: sessionId,
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    await _messageInjector.injectOutlineFactsAndFiles(
      content: content,
      primaryRef: primaryRef,
      messages: messages,
      markStage: markStage,
    );
    return (primaryRef: primaryRef, chapterContent: chapterContent);
  }"""
assert d.count(A) == 1, "injectContext"
d = d.replace(A, N)
print("OK injectContext split")

# ── 2. _loadSessionContext：步骤 1（写消息+校验）抽为 _writeUserMessage ──
A = """    // 1. 写入用户消息（批次71：@ 引用快照随 user 消息落库）
    // ADR-C84：返回 id 供发送后立即上屏（不等 AI 回复）
    // D2：落库前显式校验会话存在性（R-028 边界防御）。会话可能已被删除/清库，
    // UI 持有的过期 ID 直接 INSERT 会外键约束失败且报错不可读 → 明确抛错走 onError。
    if (!await _sessionRepo.sessionExists(sessionId)) {
      throw Exception('会话不存在或已被删除，请重新打开教练面板');
    }
    final userMessageId = await _sessionRepo.addMessage(
      sessionId,
      'user',
      content,
      referencesJson: options.referencesJson,
    );
    debugPrint('[ChatService] 步骤1: user 消息已写入 id=$userMessageId');

    // 2. 获取历史消息（已含 user）"""
N = """    // 1. 写入用户消息（批次71：@ 引用快照随 user 消息落库；D2 落库前校验会话）
    final userMessageId = await _writeUserMessage(
      sessionId,
      content,
      options,
    );

    // 2. 获取历史消息（已含 user）"""
assert d.count(A) == 1, "loadSessionContext"
d = d.replace(A, N)
print("OK loadSessionContext step1")

# 追加 _writeUserMessage helper（插在 _loadSessionContext 函数之后）
A = """      activeProblems: activeProblems,
      isOutlineContext: isOutlineContext,
    );
  }

  /// P2-8：大纲语境判定"""
N = """      activeProblems: activeProblems,
      isOutlineContext: isOutlineContext,
    );
  }

  /// P2 收尾：写用户消息（会话存在性校验 + 落库 + 快照）。R-019 拆出。
  ///
  /// D2：会话可能已被删除/清库，UI 持有的过期 ID 直接 INSERT 会外键约束失败
  /// 且报错不可读 → 落库前显式校验，明确抛错走 onError。
  Future<String> _writeUserMessage(
    String sessionId,
    String content,
    SendMessageOptions options,
  ) async {
    if (!await _sessionRepo.sessionExists(sessionId)) {
      throw Exception('会话不存在或已被删除，请重新打开教练面板');
    }
    final id = await _sessionRepo.addMessage(
      sessionId,
      'user',
      content,
      referencesJson: options.referencesJson,
    );
    debugPrint('[ChatService] 步骤1: user 消息已写入 id=$id');
    return id;
  }

  /// P2-8：大纲语境判定"""
assert d.count(A) == 1, "helper anchor"
d = d.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK helpers appended")
