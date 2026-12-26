// ─────────────────────────────────────────────────────────────
// diagnosis_schema_attribution_test — schema 失败带字段级归因（回执 §28.5 / §29.1）
//
// 守的是什么：
//   ① 二次校验（schema）不通过时，`validateDiagnosisBlock` 必须带出**首个出错字段名**，
//      而不是只返回 `diagnosis=null` —— 后者让失败卡 reason 落到 `unknown`（垃圾桶）。
//   ② tracker 必须把字段名合成 `schema_invalid:<field>`，归 `parse_failed`；
//      parser 自己已拒时以 parser 的码为准（更具体）。
//   ③ 全合法块 / 块内非法 JSON（catch 分支）都**不得伪造**归因。
//   ④ 口径回归：severity / evidence / explanation 仍**两侧同拒**（契约组6 锁着），
//      只有 name 降级为「按 id 回填」（§二十八 已裁）——本次曾试过四条一起降级，
//      被 `diagnosis_lock_contract_test` 当场判红，已回退，留此组防回潮。
//
// 为什么用「构造 ParseResult + 真块文本」而不是真机：
//   真实链路上 parser 已前置拦截同型畸形（`syndrome_id_not_string` 等仍在
//   `kDiagnosisRejectReasons` 里），validator 的 schema 分支在真机上是**保险丝**，
//   触发不了。这条通道的可验证面就是单测：输入可控可重复，且走的是真代码路径
//   （真 `DiagnosisCapabilityImpl` + 真 `validateDiagnosisBlock` + 真 tracker）。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:writingcoach/contracts/diagnosis_capability.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_block_schema_validate.dart';
import 'package:writingcoach/services/diagnosis_failure_reason.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/diagnosis_parser.dart';
import 'package:writingcoach/services/error_handler.dart';
import 'package:writingcoach/types/teaching_types.dart';

const String kStart = '[YS_DIAGNOSIS]';
const String kEnd = '[/YS_DIAGNOSIS]';

Map<String, Object?> _syndrome({
  Object? id = 'P001',
  Object? name = '情绪标签化',
  Object? severity = 'L1',
  Object? evidence = const ['楼道里那盏灯'],
  Object? explanation = '直接说情绪',
}) => <String, Object?>{
  'syndrome_id': id,
  'name': name,
  'severity': severity,
  'evidence': evidence,
  'explanation': explanation,
};

Map<String, Object?> _diag({Object? syndromes}) => <String, Object?>{
  'syndromes': syndromes ?? <Object?>[_syndrome()],
  'suggested_actions': const ['A002'],
  'confidence': 0.7,
};

String _block(Object json) => '$kStart${jsonEncode(json)}$kEnd';

const String kChapter = '楼道的灯又坏了。他摸着墙往下走，数到第七级台阶时停住。';

void main() {
  const capability = DiagnosisCapabilityImpl();

  /// 真 parser 跑一个合法块，得到「parser 放行」的 ParseResult ——
  /// 作为 schema 分支的输入（与真机同形：parser 放行 ⇒ 下游二次校验）。
  ParseResult parsedOk() {
    final r = capability.parseDiagnosis('${_block(_diag())}\n本章写得直。');
    expect(r.diagnosis, isNotNull, reason: '前置：合法块必须过 parser');
    expect(r.rejectReason, isNull, reason: '前置：合法块不得被 parser 拒');
    return r;
  }

  group('组1 validateDiagnosisBlock 带字段级归因', () {
    test('坏 syndrome_id（parser 本会拒的形态）⇒ schemaErrorField 指名字段', () {
      // parser 放行的是合法块；二次校验看到的是另一份文本（块内 id 变 123）。
      final raw = parsedOk();
      final out = validateDiagnosisBlock(
        fullContent: _block(_diag(syndromes: [_syndrome(id: 123)])),
        rawParse: raw,
        displayContent: raw.displayContent,
        diagnosis: raw.diagnosis,
        attitude: AttitudeLevel.gentle,
        diagnosisCapability: capability,
        onJsonDecodeFailed: (_, _, _) {},
      );
      expect(
        out.schemaErrorField,
        'syndromes[0].syndrome_id',
        reason: '必须指出具体字段，否则下游只能落 unknown',
      );
      expect(out.diagnosis, isNull, reason: 'schema 不过 ⇒ 不给诊断（口径不变）');
    });

    test('反例：全合法块 ⇒ 不伪造归因，诊断照常给', () {
      final raw = parsedOk();
      final out = validateDiagnosisBlock(
        fullContent: _block(_diag()),
        rawParse: raw,
        displayContent: raw.displayContent,
        diagnosis: raw.diagnosis,
        attitude: AttitudeLevel.gentle,
        diagnosisCapability: capability,
        onJsonDecodeFailed: (_, _, _) {},
      );
      expect(out.schemaErrorField, isNull);
      expect(out.diagnosis, isNotNull);
    });

    test('反例：块内不是合法 JSON ⇒ 走 catch，沿用 rawParse，不伪造归因', () {
      final raw = parsedOk();
      final out = validateDiagnosisBlock(
        fullContent: '$kStart这[不是json$kEnd',
        rawParse: raw,
        displayContent: raw.displayContent,
        diagnosis: raw.diagnosis,
        attitude: AttitudeLevel.gentle,
        diagnosisCapability: capability,
        onJsonDecodeFailed: (_, _, _) {},
      );
      expect(out.schemaErrorField, isNull, reason: 'decode 失败不是 schema 失败');
      expect(out.diagnosis, isNotNull, reason: '沿用 rawParse（原逻辑一字未改）');
    });
  });

  group('组2 四字段口径（仅 name 降级，其余保持两侧同拒）', () {
    test('severity=L9 ⇒ 仍整块拒（与 parser 同名拒因同口径）', () {
      final v = capability.validateDiagnosisOutput(
        'x',
        _diag(syndromes: [_syndrome(severity: 'L9')]),
        attitude: AttitudeLevel.gentle,
      );
      expect(v.jsonValidation.valid, isFalse);
      expect(v.diagnosis, isNull);
      expect(v.jsonValidation.errors.first.field, 'syndromes[0].severity');
    });

    test('evidence 非数组 ⇒ 仍整块拒（契约组6「容器判据不变」）', () {
      final v = capability.validateDiagnosisOutput(
        'x',
        _diag(syndromes: [_syndrome(evidence: 123)]),
        attitude: AttitudeLevel.gentle,
      );
      expect(v.jsonValidation.valid, isFalse);
      expect(v.diagnosis, isNull);
      expect(v.jsonValidation.errors.first.field, 'syndromes[0].evidence');
    });

    test('explanation 非字符串 ⇒ 仍整块拒', () {
      final v = capability.validateDiagnosisOutput(
        'x',
        _diag(
          syndromes: [
            _syndrome(explanation: {'a': 1}),
          ],
        ),
        attitude: AttitudeLevel.gentle,
      );
      expect(v.jsonValidation.valid, isFalse);
      expect(v.diagnosis, isNull);
    });

    test('name 非字符串 ⇒ 放行并按 id 回填注册表真名（§二十八 已裁）', () {
      final v = capability.validateDiagnosisOutput(
        'x',
        _diag(syndromes: [_syndrome(name: 123)]),
        attitude: AttitudeLevel.gentle,
      );
      expect(v.jsonValidation.valid, isTrue);
      expect(v.diagnosis!.syndromes.single.name, '情绪标签化');
    });

    test('反例：syndrome_id 仍严格拒（注册表主键无法兜底）', () {
      final v = capability.validateDiagnosisOutput(
        'x',
        _diag(syndromes: [_syndrome(id: 123)]),
        attitude: AttitudeLevel.gentle,
      );
      expect(v.jsonValidation.valid, isFalse);
      expect(v.diagnosis, isNull);
      expect(v.jsonValidation.errors.first.field, 'syndromes[0].syndrome_id');
    });
  });

  group('组3 tracker 合成 schema_invalid 拒因', () {
    late AppDatabase db;
    late SessionRepository sessionRepo;
    late DiagnosisFailureTracker tracker;
    late String sessionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      sessionRepo = SessionRepository(db);
      tracker = DiagnosisFailureTracker(sessionRepo: sessionRepo);
      sessionId = await sessionRepo.createBlankSession(title: 'schema 归因测试');
      ErrorHandler.instance.resetForTesting();
      ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
    });

    tearDown(() async {
      ErrorHandler.instance.resetForTesting();
      await db.close();
    });

    Future<List<dynamic>> failureLogs() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final rows = await ErrorLogRepository(
        db,
      ).queryErrorLogs(query: ErrorLogQuery(limit: 100));
      return rows
          .where((r) => r.context?['event'] == kDiagnosisFailureEvent)
          .toList();
    }

    test('只给 schemaErrorField ⇒ reason=parse_failed、detail 带字段名', () async {
      await tracker.record(
        sessionId: sessionId,
        attempted: true,
        success: false,
        schemaErrorField: 'syndromes[0].syndrome_id',
        syndromeCount: 1,
      );
      final logs = await failureLogs();
      expect(logs, hasLength(1));
      expect(
        logs.single.context?['reason'],
        kDiagnosisFailureParseFailed,
        reason: 'unknown 不再是这条路的下场',
      );
      expect(
        logs.single.context?['detail'],
        'schema_invalid:syndromes[0].syndrome_id',
      );

      final msgs = await sessionRepo.listMessages(sessionId);
      final card = msgs.firstWhere((m) => m.messageType == 'diagnosis_failed');
      expect(card.content, contains(kDiagnosisFailureParseFailed));
    });

    test('parser 已拒 + schema 字段同时存在 ⇒ 用 parser 的码（更具体）', () async {
      await tracker.record(
        sessionId: sessionId,
        attempted: true,
        success: false,
        rejectReason: 'confidence_invalid',
        schemaErrorField: 'syndromes[0].severity',
        syndromeCount: 1,
      );
      final logs = await failureLogs();
      expect(logs.single.context?['detail'], 'confidence_invalid');
      expect(logs.single.context?['reason'], kDiagnosisFailureParseFailed);
    });

    test('反例：两者皆无 ⇒ 仍兜底 unknown（不冒充已知）', () async {
      await tracker.record(
        sessionId: sessionId,
        attempted: true,
        success: false,
        syndromeCount: 1,
      );
      final logs = await failureLogs();
      expect(logs.single.context?['reason'], kDiagnosisFailureUnknown);
      expect(logs.single.context?['detail'], isNull);
    });

    test('反例：成功轮次带 schemaErrorField ⇒ 只留痕、不插卡、不计数', () async {
      // 错配输入（success 却带 schema 字段）在真机上不会同时出现，但一旦上游接线
      // 错位，必须能看见 —— 与原逻辑「success 且有 rejectReason 就 _log」同向。
      await tracker.record(
        sessionId: sessionId,
        attempted: true,
        success: true,
        schemaErrorField: 'syndromes[0].severity',
        syndromeCount: 1,
      );
      expect(tracker.consecutiveFailsOf(sessionId), 0);
      final msgs = await sessionRepo.listMessages(sessionId);
      expect(msgs.where((m) => m.messageType == 'diagnosis_failed'), isEmpty);
      expect(await failureLogs(), hasLength(1));
    });
  });

  group('组4 真日志语料重放（§二十六 失败那次的原始块）', () {
    test('name:123 的原始块经 parser ⇒ 仍出诊断（修② 回归）', () {
      // 摘自 outputs/device-batch/t20261225-novel 那次失败的形状。
      final raw = capability.parseDiagnosis(
        '${_block(_diag(syndromes: [_syndrome(name: 123)]))}\n本章写得直。',
      );
      expect(raw.diagnosis, isNotNull);
      expect(raw.rejectReason, isNull);
      expect(raw.notes, contains('syndrome_name_not_string'));
      expect(raw.diagnosis!.syndromes.single.name, '情绪标签化');
    });
  });
}
