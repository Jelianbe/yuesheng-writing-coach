// ─────────────────────────────────────────────────────────────
// T-20261224-18 截断静默成功闸（P1 正确性伤 · 先修）
//
// 缺陷（写死）：夹具 truncate_stream（35 字半截帧后断连、无 [DONE]）实测，
//   半截正文被当成正常 assistant 回复落库（messageId 1a291d04…），
//   用户拿到半截诊断当完整结论，无失败出口 / 无提示 / 无重试入口。
//
// 本卡验收三样（缺一不算修）：
//   ① 明确失败出口：缺 [DONE] / 帧不完整 ⇒ 走失败分支，落 error_logs + 失败卡；
//   ② 用户可见提示：诊断卡 / 气泡看得出「这次没跑完」；
//   ③ 重试入口：失败卡上能直接重试（复用既有失败卡重试能力，不新造 UI）。
//
// 测试分层：
//   A · 纯分类闸 classifyTruncationFailure：在「有正文帧、无 [DONE]、流结束」的
//       序列终态上判失败；反例钉死正常散文（有 [DONE]）、已出诊断块、零内容
//       三种情形不得误判（不误伤散文 / 不抢 empty_stream 既有口径）。
//   B · 跟踪器传输层失败登记 recordTransportFailure：计数 +1、插一张失败卡、
//       落一条 diagnosis_failure 留痕（reason 复用在册既有码，不新造）。
//
// 口径：reason 复用 llm_call_failed（传输层未完整返回）；empty_stream 是
// 「调用成功但零内容」，本轮有半截正文，不适用；parse_failed 是解析器对合法
// 载荷的判定，本轮没有可判的合法诊断 JSON，不适用。
// ─────────────────────────────────────────────────────────────

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/error_handler.dart';

void main() {
  group('A · 截断静默成功闸分类器', () {
    test('有半截正文 + 无 [DONE] + 未解析出诊断 ⇒ 归 llm_call_failed（期望失败）', () {
      // 序列终态：正文帧已到达（fullContent 非空），流结束仍未见 [DONE]，
      // 解析无诊断块。这正是 truncate_stream 夹具的真实形态。
      expect(
        classifyTruncationFailure(
          sawDone: false,
          hasContent: true,
          hasDiagnosis: false,
        ),
        kDiagnosisFailureLlmCallFailed,
        reason: '半截正文被静默落库必须判为失败出口',
      );
    });

    test('反例：正常散文回复（有 [DONE]）⇒ null，不得误伤散文', () {
      expect(
        classifyTruncationFailure(
          sawDone: true,
          hasContent: true,
          hasDiagnosis: false,
        ),
        isNull,
      );
    });

    test('反例：未见 [DONE] 但已解析出诊断块 ⇒ null（保留既有断流标记，不走失败卡）', () {
      expect(
        classifyTruncationFailure(
          sawDone: false,
          hasContent: true,
          hasDiagnosis: true,
        ),
        isNull,
      );
    });

    test('反例：未见 [DONE] 且零内容 ⇒ null（归 empty_stream 既有路径，不抢口径）', () {
      expect(
        classifyTruncationFailure(
          sawDone: false,
          hasContent: false,
          hasDiagnosis: false,
        ),
        isNull,
      );
    });

    test('反例：有 [DONE] 且已出诊断 ⇒ null（正常诊断成功）', () {
      expect(
        classifyTruncationFailure(
          sawDone: true,
          hasContent: true,
          hasDiagnosis: true,
        ),
        isNull,
      );
    });
  });

  group('B · 跟踪器传输层失败登记', () {
    late AppDatabase db;
    late SessionRepository sessionRepo;
    late DiagnosisFailureTracker tracker;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      sessionRepo = SessionRepository(db);
      tracker = DiagnosisFailureTracker(sessionRepo: sessionRepo);
      sessionId = await sessionRepo.createBlankSession(title: 'T-18 截断闸测试');
      ErrorHandler.instance.resetForTesting();
      ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
    });

    tearDown(() async {
      ErrorHandler.instance.resetForTesting();
      await db.close();
    });

    Future<int> failedCardCount() async {
      final msgs = await sessionRepo.listMessages(sessionId);
      return msgs.where((m) => m.messageType == 'diagnosis_failed').length;
    }

    Future<List<dynamic>> failureLogs() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final rows = await ErrorLogRepository(
        db,
      ).queryErrorLogs(query: ErrorLogQuery(limit: 100));
      return rows.where((r) {
        final ctx = r.context;
        return ctx != null && ctx['event'] == kDiagnosisFailureEvent;
      }).toList();
    }

    test('截断失败登记 ⇒ 计数 +1、插一张失败卡、留痕 reason=llm_call_failed path=send', () async {
      String? markedReason;
      await tracker.recordTransportFailure(
        sessionId: sessionId,
        reason: kDiagnosisFailureLlmCallFailed,
        failureContent: '本章雨夜场景刚写到一半，医生忽然起身推门',
        onMarkLastUserFailed: (reason) => markedReason = reason,
      );

      expect(tracker.consecutiveFailsOf(sessionId), 1, reason: '失败必须计入连续失败');
      expect(
        markedReason,
        kDiagnosisFailureLlmCallFailed,
        reason: '最后 user 行须按既有失败卡口径标失败（重试锚点）',
      );
      expect(await failedCardCount(), 1, reason: '每次失败都插失败卡（重试入口载体）');

      final logs = await failureLogs();
      expect(logs, hasLength(1), reason: '截断必须落一条 diagnosis_failure 留痕');
      final ctx = logs.single.context!;
      expect(ctx['reason'], kDiagnosisFailureLlmCallFailed);
      expect(ctx['path'], 'send');
      expect(ctx['failureCount'], 1);
      expect(ctx.containsKey('sessionId'), isFalse);
    });

    test('反例：传输层失败不写 parse 路径（不冒充解析失败）', () async {
      await tracker.recordTransportFailure(
        sessionId: sessionId,
        reason: kDiagnosisFailureLlmCallFailed,
      );
      final logs = await failureLogs();
      expect(logs.single.context?['path'], isNot('parse'));
    });
  });
}
