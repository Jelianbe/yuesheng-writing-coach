# -*- coding: utf-8 -*-
"""P2 收尾：_injectContext 拆分（抽 _injectBaseContext）落地版。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\services\chat_service.dart"
d = open(p, encoding="utf-8").read()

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
assert d.count(A) == 1, "injectContext A"
d = d.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK injectContext split")
