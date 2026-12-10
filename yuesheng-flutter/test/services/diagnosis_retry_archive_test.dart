// ─────────────────────────────────────────────────────────────
// diagnosis_retry_archive_test — T-20261210-03 AC1/AC2/AC3 回归钉
//
// 卡面红因：重试收口把失败卡的半截行 / 失败卡**物理删除**，删完没有任何
// 入口能回答「删掉的是什么」；raw 响应全文也从不落库。
//
// 本用例钉四件事：
//   1. AC1 失败轮指纹：失败轮写 `error_logs` 时 `context` 带 contentLen/
//      prefixHash；**没给内容就不写键**（缺键不伪造）。
//   2. AC2 删除前归档：归档行数 = 传入行数，列集合 = 卡面枚举的五列 + id。
//   3. AC3 不存正文：归档表里**没有 content 列**，任何一列都不含原文。
//   4. 指纹口径：前缀 200 字符参与 hash，超出部分只计长度不影响 hash。
// ─────────────────────────────────────────────────────────────

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/data/database/database.dart';
import 'package:writingcoach/data/repositories/error_log_repository.dart';
import 'package:writingcoach/data/repositories/session_repository.dart';
import 'package:writingcoach/services/diagnosis_failure_tracker.dart';
import 'package:writingcoach/services/diagnosis_retry_archive.dart';
import 'package:writingcoach/services/error_handler.dart';

const String _kRaw = '好的，下面是我看到的三个问题。第一处出现在第 3 段，节奏在这里塌了一次……';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('指纹口径', () {
    test('长度按 String.length 计，hash 取前 200 字符', () {
      final long = 'x' * 500;
      final fp = fingerprintOf(long);
      expect(fp.contentLen, 500);
      // 200 字符之后的差异不影响 hash（只影响长度）
      final samePrefix = '${'x' * 200}${'y' * 300}';
      expect(fingerprintOf(samePrefix).prefixHash, fp.prefixHash);
      expect(fingerprintOf(samePrefix).contentLen, 500);
    });

    test('不同前 200 字符 ⇒ 不同 hash（不是恒定值）', () {
      expect(
        fingerprintOf('甲' * 200).prefixHash,
        isNot(fingerprintOf('乙' * 200).prefixHash),
      );
    });

    test('空串照算，不返回 null（0 长度 ≠ 缺键）', () {
      final fp = fingerprintOf('');
      expect(fp.contentLen, 0);
      expect(fp.prefixHash.length, 16);
    });

    test('contextKeys 的键名逐字 = 卡面判据用词', () {
      final fp = fingerprintOf(_kRaw);
      expect(fp.toContextKeys().keys, ['contentLen', 'prefixHash']);
      expect(fp.toContextKeys()['contentLen'], _kRaw.length);
    });
  });

  group('AC2 归档行', () {
    test('归档行数 = 传入条数，且指纹与内容一致', () async {
      final archive = DiagnosisRetryArchive(db);
      final rows = <ArchiveCandidate>[
        ArchiveCandidate(
          messageId: 'm1',
          role: 'assistant',
          messageType: 'text',
          content: _kRaw,
        ),
        ArchiveCandidate(
          messageId: 'm2',
          role: 'assistant',
          messageType: 'diagnosis_failed',
          content: '',
        ),
        ArchiveCandidate(
          messageId: 'm3',
          role: 'user',
          messageType: 'text',
          content: '我觉得这个诊断不对，重来',
        ),
      ];
      final written = await archive.archiveRows(rows);
      expect(written, 3);

      final read = await archive.readAll();
      expect(read.length, 3);
      expect(read.map((e) => e.messageId), containsAll(['m1', 'm2', 'm3']));
      final first = read.firstWhere((e) => e.messageId == 'm1');
      expect(first.contentLen, _kRaw.length);
      expect(first.prefixHash, fingerprintOf(_kRaw).prefixHash);
      expect(first.role, 'assistant');
      expect(first.messageType, 'text');
      expect(first.deletedAt, greaterThan(0));
    });

    test('重复调用不覆盖既有行（每次写入都是新 id）', () async {
      final archive = DiagnosisRetryArchive(db);
      final one = ArchiveCandidate(
        messageId: 'mx',
        role: 'assistant',
        messageType: 'text',
        content: 'a',
      );
      expect(await archive.archiveRows([one]), 1);
      expect(await archive.archiveRows([one]), 1);
      expect((await archive.readAll()).length, 2);
    });
  });

  group('AC3 不存正文', () {
    test('表里没有 content / text / body 列（列集合 = id + 五列）', () async {
      final cols = await db
          .customSelect('PRAGMA table_info(diagnosis_retry_archive)')
          .get();
      final names = cols.map((r) => r.read<String>('name')).toSet();
      expect(names, {
        'id',
        'message_id',
        'role',
        'message_type',
        'content_len',
        'prefix_hash',
        'deleted_at',
      });
      for (final banned in ['content', 'text', 'body', 'raw']) {
        expect(names.contains(banned), isFalse, reason: '表内不得有正文列 $banned');
      }
    });

    test('归档行任何列都不含原文片段', () async {
      final archive = DiagnosisRetryArchive(db);
      await archive.archiveRows([
        ArchiveCandidate(
          messageId: 'm1',
          role: 'assistant',
          messageType: 'text',
          content: _kRaw,
        ),
      ]);
      final row = (await archive.readAll()).single;
      final serialized = jsonEncode({
        'id': row.id,
        'messageId': row.messageId,
        'role': row.role,
        'messageType': row.messageType,
        'contentLen': row.contentLen,
        'prefixHash': row.prefixHash,
        'deletedAt': row.deletedAt,
      });
      expect(serialized.contains(_kRaw.substring(0, 10)), isFalse);
    });
  });

  group('AC1 失败轮指纹（error_logs 侧）', () {
    test('带内容 ⇒ context 出现 contentLen / prefixHash', () async {
      final repo = ErrorLogRepository(db);
      await repo.insertErrorLog(
        level: 'warn',
        category: 'general',
        message: '[diagnosis_failure] path=parse reason=parse_failed',
        context: {
          'event': 'diagnosis_failure',
          'path': 'parse',
          'reason': 'parse_failed',
          ...fingerprintOf(_kRaw).toContextKeys(),
        },
      );
      final rows = await db.select(db.errorLogs).get();
      final ctx = jsonDecode(rows.single.context!) as Map<String, dynamic>;
      expect(ctx['contentLen'], _kRaw.length);
      expect(ctx['prefixHash'], fingerprintOf(_kRaw).prefixHash);
    });

    test('不带内容 ⇒ 两个键**不出现**（缺键不伪造）', () async {
      final repo = ErrorLogRepository(db);
      await repo.insertErrorLog(
        level: 'warn',
        category: 'general',
        message: '[diagnosis_failure] path=parse reason=parse_failed',
        context: {
          'event': 'diagnosis_failure',
          'path': 'parse',
          'reason': 'parse_failed',
        },
      );
      final rows = await db.select(db.errorLogs).get();
      final ctx = jsonDecode(rows.single.context!) as Map<String, dynamic>;
      expect(ctx.containsKey('contentLen'), isFalse);
      expect(ctx.containsKey('prefixHash'), isFalse);
    });
  });

  test('回滚语句是「删表」且幂等（可回滚路径本身可用）', () async {
    expect(
      DiagnosisRetryArchive.kDropTableSql,
      contains('DROP TABLE IF EXISTS'),
    );
    await db.customStatement(DiagnosisRetryArchive.kDropTableSql);
    // 删表后再删一次不抛（IF EXISTS ⇒ 幂等）
    await db.customStatement(DiagnosisRetryArchive.kDropTableSql);
  });

  test('端到端：tracker 失败轮 ⇒ error_logs 带两键', () async {
    ErrorHandler.instance.attachRepository(ErrorLogRepository(db));
    final tracker = DiagnosisFailureTracker(sessionRepo: SessionRepository(db));
    await tracker.record(
      sessionId: 's1',
      attempted: true,
      success: false,
      rejectReason: 'no_block',
      failureContent: _kRaw,
    );
    // captureError 落库是 unawaited ⇒ 让微任务跑完
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final rows = await db.select(db.errorLogs).get();
    final failRows = rows.where((r) {
      final raw = r.context;
      if (raw == null) return false;
      final decoded = jsonDecode(raw);
      return decoded is Map && decoded['event'] == 'diagnosis_failure';
    }).toList();
    expect(failRows.length, 1, reason: '一次失败只落一行 diagnosis_failure');
    final ctx = jsonDecode(failRows.single.context!) as Map<String, dynamic>;
    expect(ctx['event'], 'diagnosis_failure');
    expect(ctx['contentLen'], _kRaw.length);
    expect(ctx['prefixHash'], fingerprintOf(_kRaw).prefixHash);
  });
}
